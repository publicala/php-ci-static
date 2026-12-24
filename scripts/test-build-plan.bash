#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=scripts/build-plan.bash
source "$root/scripts/build-plan.bash"

fail() {
  echo "::error::$1"
  exit 1
}

assert_equals() {
  local expected="$1"
  local actual="$2"
  local message="$3"

  [[ "$actual" == "$expected" ]] || fail "$message (expected '$expected', got '$actual')"
}

assert_fails() {
  local message="$1"
  shift

  if "$@" >/dev/null 2>&1; then
    fail "$message"
  fi
}

# Answers like php.net's releases API: the newest patch per series,
# and an error object for a series it does not know.
curl() {
  case "${*: -1}" in
    *version=8.3) echo '{"version":"8.3.36","date":"21 Oct 2026"}' ;;
    *version=8.4) echo '{"version":"8.4.27","date":"21 Oct 2026"}' ;;
    *version=8.5) echo '{"version":"8.5.12","date":"21 Oct 2026"}' ;;
    *version=8.6) echo '{"version":"8.6.0"}' ;;
    *version=8.7) echo '{"version":"8.70.1"}' ;;
    *) echo '{"error":"Unknown version"}' ;;
  esac
}

# Only php-8.3.36 is published, and php-8.5.12 is a leftover draft.
gh() {
  case "$3" in
    php-8.3.36) echo 'false' ;;
    php-8.5.12) echo 'true' ;;
    *)
      echo 'release not found' >&2
      return 1
      ;;
  esac
}

test_latest_patch_reads_php_net() {
  assert_equals '8.4.27' "$(php_ci_static_latest_patch 8.4)" \
    "the newest patch should come from php.net"
}

test_latest_patch_rejects_unknown_series() {
  assert_fails "an unknown series should fail" php_ci_static_latest_patch 7.9
}

test_latest_patch_rejects_patch_from_another_series() {
  assert_fails "8.70.1 must not pass as a patch of 8.7" php_ci_static_latest_patch 8.7
}

test_latest_patch_fails_when_php_net_is_unreachable() {
  (
    # shellcheck disable=SC2329 # invoked by php_ci_static_latest_patch
    curl() {
      return 22
    }
    assert_fails "an unreachable php.net should fail" php_ci_static_latest_patch 8.4
  )
}

test_scheduled_matrix_builds_only_unpublished_patches() {
  assert_equals '[{"series":"8.4","version":"8.4.27","tag":"php-8.4.27"},{"series":"8.5","version":"8.5.12","tag":"php-8.5.12"},{"series":"8.6","version":"8.6.0","tag":"php-8.6.0"}]' \
    "$(php_ci_static_build_matrix schedule 2>/dev/null)" \
    "a scheduled run should skip published patches and rebuild drafts"
}

test_scheduled_matrix_is_empty_when_everything_is_published() {
  (
    # shellcheck disable=SC2329
    php_ci_static_release_is_published() { return 0; }
    assert_equals '[]' "$(php_ci_static_build_matrix schedule 2>/dev/null)" \
      "a scheduled run with nothing new should build nothing"
  )
}

test_release_tag_carries_the_revision_of_a_rebuilt_patch() {
  assert_equals 'php-8.5.14-r1' "$(php_ci_static_release_tag 8.5.14)" \
    "a patch with a second build should publish under its revision"
  assert_equals 'php-8.5.15' "$(php_ci_static_release_tag 8.5.15)" \
    "the next patch should publish without a revision"
}

test_scheduled_matrix_builds_an_unpublished_revision() {
  (
    # shellcheck disable=SC2329
    php_ci_static_release_tag() { echo "php-$1-r1"; }
    assert_equals '{"series":"8.3","version":"8.3.36","tag":"php-8.3.36-r1"}' \
      "$(php_ci_static_build_matrix schedule 2>/dev/null | jq -c '.[0]')" \
      "a published patch should build again under an unpublished revision"
  )
}

test_channel_pointer_keeps_the_plain_release_first() {
  assert_equals 'https://example.com/php-8.5.15' \
    "$(php_ci_static_channel_pointer https://example.com 8.5.15 php-8.5.15)" \
    "a first build should name one release"
  assert_equals $'https://example.com/php-8.5.14\nhttps://example.com/php-8.5.14-r1' \
    "$(php_ci_static_channel_pointer https://example.com 8.5.14 php-8.5.14-r1)" \
    "a revision should follow the release that older actions accept"
}

test_tag_is_older_orders_patches_and_revisions() {
  local older newer
  while read -r older newer; do
    php_ci_static_tag_is_older "$older" "$newer" || fail "$older should be older than $newer"
    assert_fails "$newer must not be older than $older" php_ci_static_tag_is_older "$newer" "$older"
  done <<'TAGS'
php-8.5.14 php-8.5.14-r1
php-8.5.14-r2 php-8.5.14-r10
php-8.5.14-r1 php-8.5.15
php-8.5.9 php-8.5.14
TAGS
  assert_fails "a tag must not be older than itself" php_ci_static_tag_is_older php-8.5.14-r1 php-8.5.14-r1
}

test_manual_matrix_builds_every_series() {
  assert_equals '[{"series":"8.3","version":"8.3.36","tag":"php-8.3.36"},{"series":"8.4","version":"8.4.27","tag":"php-8.4.27"},{"series":"8.5","version":"8.5.12","tag":"php-8.5.12"},{"series":"8.6","version":"8.6.0","tag":"php-8.6.0"}]' \
    "$(php_ci_static_build_matrix workflow_dispatch)" \
    "a manual run should build every series at its newest patch"
}

test_manual_matrix_limits_build_to_one_supported_series() {
  assert_equals '[{"series":"8.6","version":"8.6.0","tag":"php-8.6.0"}]' \
    "$(php_ci_static_build_matrix workflow_dispatch 8.6)" \
    "a targeted build should only include the requested series"
  assert_fails "an unsupported series should fail" php_ci_static_build_matrix workflow_dispatch 8.7
}

test_matrix_fails_when_any_series_cannot_be_resolved() {
  (
    # shellcheck disable=SC2329
    php_ci_static_latest_patch() {
      [[ "$1" != "8.6" ]] || return 1
      echo "$1.0"
    }
    assert_fails "an unresolvable series should fail the whole matrix" php_ci_static_build_matrix push
  )
}

test_latest_patch_reads_php_net
test_latest_patch_rejects_unknown_series
test_latest_patch_rejects_patch_from_another_series
test_latest_patch_fails_when_php_net_is_unreachable
test_scheduled_matrix_builds_only_unpublished_patches
test_scheduled_matrix_is_empty_when_everything_is_published
test_release_tag_carries_the_revision_of_a_rebuilt_patch
test_scheduled_matrix_builds_an_unpublished_revision
test_channel_pointer_keeps_the_plain_release_first
test_tag_is_older_orders_patches_and_revisions
test_manual_matrix_builds_every_series
test_manual_matrix_limits_build_to_one_supported_series
test_matrix_fails_when_any_series_cannot_be_resolved

echo "build plan tests passed"
