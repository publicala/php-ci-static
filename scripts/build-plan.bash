#!/usr/bin/env bash

# Print the newest released patch for a PHP series (e.g. 8.4 -> 8.4.27),
# as published by php.net. Returns non-zero when php.net is unreachable or
# answers with anything other than a patch of the requested series.
php_ci_static_latest_patch() {
  local series="$1"
  local version

  version="$(curl --retry 5 --retry-delay 3 --retry-all-errors -fsSL \
    "https://www.php.net/releases/index.php?json&version=${series}" \
    | jq -r '.version // empty' 2>/dev/null || true)"

  if [[ ! "$version" =~ ^${series//./\\.}\.[0-9]+$ ]]; then
    echo "::error::php.net did not return a patch release for PHP ${series} (got '${version}')" >&2
    return 1
  fi

  printf '%s\n' "$version"
}

# Print the tag that a build of a PHP patch publishes under. Releases are
# immutable, so a second build of a published patch needs a revision.
php_ci_static_release_tag() {
  local version="$1"

  case "$version" in
    8.3.38 | 8.4.29 | 8.5.14 | 8.6.1) printf 'php-%s-r1\n' "$version" ;;
    *) printf 'php-%s\n' "$version" ;;
  esac
}

# Print the channel pointer for a release. Action versions that accept only
# php-X.Y.Z tags read the first line, and later ones read the last.
php_ci_static_channel_pointer() {
  local releases="$1" version="$2" tag="$3"

  printf '%s\n' "$releases/php-$version"
  if [[ "$tag" != "php-$version" ]]; then
    printf '%s\n' "$releases/$tag"
  fi
}

# Whether a php-* tag names an older build than another one.
php_ci_static_tag_is_older() {
  local tag="$1" other="$2"

  [[ "$tag" != "$other" && "$(printf '%s\n' "$tag" "$other" | sort -V | head -n1)" == "$tag" ]]
}

php_ci_static_release_is_published() {
  local tag="$1"

  [[ "$(gh release view "$tag" --json isDraft --jq '.isDraft' 2>/dev/null)" == "false" ]]
}

# Print the build matrix as a JSON array of {series, version, tag} objects. A
# scheduled run builds only the series whose newest patch has no published
# release yet, so it can poll often and stay idle between PHP releases.
# Manual runs can select one series. Pushes validate the whole build.
php_ci_static_build_matrix() {
  local event="$1" requested="${2:-}"
  local series version tag
  local entries=() supported=(8.3 8.4 8.5 8.6)

  for series in "${supported[@]}"; do
    if [[ -n "$requested" && "$requested" != "$series" ]]; then
      continue
    fi

    version="$(php_ci_static_latest_patch "$series")" || return 1
    tag="$(php_ci_static_release_tag "$version")"

    if [[ "$event" == "schedule" ]] && php_ci_static_release_is_published "$tag"; then
      echo "${tag} is already published. Skipping the ${series} build." >&2
      continue
    fi

    entries+=("$(jq -cn --arg series "$series" --arg version "$version" --arg tag "$tag" '{series: $series, version: $version, tag: $tag}')")
  done

  if (( ${#entries[@]} == 0 )); then
    if [[ "$event" != "schedule" ]]; then
      echo "::error::Unsupported PHP series '$requested'. Choose from ${supported[*]}." >&2
      return 1
    fi
    echo '[]'
    return
  fi

  printf '%s\n' "${entries[@]}" | jq -cs '.'
}
