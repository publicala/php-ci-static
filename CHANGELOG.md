# Changelog

## v1.12.1

- `cli-opcache` no longer makes long processes grow. PHP kept a copy of a
  file's opcodes for every include, about 0.85 MB for each test of a Laravel
  suite, and a worker could reach its `memory_limit`. Four parallel test
  workers now peak at 1.8 GB together instead of 3.8 GB. A short command gives
  back part of its gain: `php artisan` takes 80 ms, against 58 ms before and
  160 ms without the input.

## v1.12.0

- Every PHP process exits 10 ms sooner. Imagick sleeps that long at exit to
  let OpenMP threads stop, and the static build has no OpenMP. The action and
  `scripts/install-php.bash` now set `imagick.shutdown_sleep_count=0`. An empty
  `php -r ''` takes 12 ms instead of 24 ms.

- Set `cli-opcache: true` to let PHP commands reuse the opcodes that an earlier
  command of the job compiled. On a Laravel app, `php artisan` drops from 172 ms
  to 62 ms, one Pest file from 472 ms to 298 ms, and a full parallel suite by
  8%. It needs PHP 8.5 or later. It is off by default, and the README lists
  its limits. `setup-php-vendor` forwards the input.

- The current PHP patches ship again as `php-<version>-r1`, and start child
  processes with
  `posix_spawn` instead of `fork`. `proc_open` from a process that holds 1 GB
  takes 0.7 ms instead of 14 ms. As in distro builds, a command given as an
  array is looked up in the parent's `PATH`, and `proc_open` returns `false`
  when it does not exist. These binaries need glibc 2.31 or later
  (Ubuntu 20.04, Debian 11).

## v1.11.0

- `setup-php-vendor` installs `vendor/` on a cache miss instead of failing.
  A runner can report a miss for a key that other jobs of the same run
  restore, which failed healthy consumer jobs. With `fail-on-cache-miss`
  unset, a miss now runs `composer install --no-scripts` from
  `composer.lock` and leaves a notice naming the key. `'true'` still fails
  the step and `'false'` still returns without installing. `cache-hit` still reports the restore,
  so a seed job saves the cache after the install.

## v1.10.0

- Set `php-version: '8.6'` to use PHP 8.6 with the static, system or
  Homebrew runtime. The standalone installer and `setup-php-vendor`
  also accept 8.6. Existing defaults stay the same.
- The [PHP 8.6.0 static release](https://github.com/publicala/php-ci-static/releases/tag/php-8.6.0)
  ships with [APCu 5.1.29-dev](https://github.com/krakjoe/apcu/commit/5f76aa6322da038885e4eeb2b59f9708a4266206)
  and Redis 6.4.0RC3. Optional coverage drivers use Xdebug
  3.6.0alpha1 and [PCOV 1.0.13-dev](https://github.com/krakjoe/pcov/commit/3795c08561d69ca7f55f693492de59a65a6a182d).

## v1.9.2

- Let Imagick draw SVG text. ImageMagick 7.1.2-36, in the `php-8.4.28`
  release, refuses to draw text it has no font for (`UnableToReadFont`),
  where 7.1.2-34 skipped it, and the static build reads no fontconfig. The
  action now maps the runner's DejaVu Sans (or the font `fc-match` names
  for `sans-serif`) in an ImageMagick `type.xml` and exports
  `MAGICK_CONFIGURE_PATH`, so every published release draws SVG text again
  without a rebuild. A runner with no font gets a warning.

- Check SVG text in the release build: "Verify static binary" now draws an
  SVG `<text>` through that type map, so a release whose ImageMagick cannot
  draw text fails before it ships.

## v1.9.1

- Fail when the channel pointer cannot be read, in both the composite
  action and `scripts/install-php.bash`. The frozen `latest-8.x`
  releases hold PHP 8.3.31, 8.4.21, and 8.5.6, which predate the
  October 2026 security release (CVE-2026-109618, CVE-2026-109619), so
  falling back to them could install a vulnerable PHP. The pointer read
  now retries five times before it fails.

## v1.9.0

- Add the `runtime` input. The default `static` source keeps the existing
  Linux x86_64 behavior for PHP 8.3, 8.4, and 8.5.

- Add `runtime: system` for compatibility jobs that use an official PHP
  container. The action validates that PHP on `PATH` matches the requested
  series and installs Composer. It supports PHP 7.4 and PHP 8.1 through 8.5.

- Add `runtime: homebrew` for native macOS jobs. The action installs the
  matching Homebrew PHP formula and Composer. It supports PHP 8.1 through
  8.5.

- Keep coverage modules and custom `ini-values` exclusive to the static
  source. The managed sources fail early if either unsupported option is
  requested.

## v1.8.1

- Keep PHP startup warnings out of the installed-version assert, in both the
  composite action and `scripts/install-php.bash`. A startup warning could
  land inside the `installed="$(php -r ...)"` command substitution and fail
  the assert with `installed PHP 8.5 does not match requested php-version
  8.5` — reachable by pairing `coverage: pcov` (or `xdebug`) with
  `opcache.jit` in `ini-values`. The probes, and `install-php.bash`'s closing
  `php -v | head -n1` line, now run through the new `php_ci_static_php_probe`
  helper in `scripts/runtime-assets.bash`, which closes both routes PHP has
  for putting a startup diagnostic on stdout while keeping it visible on
  stderr (rationale documented on the helper).

- Add the `ini-values-jit-with-coverage` job, pairing `coverage: pcov` with
  JIT directives and with `error_log=/dev/stdout`, so both routes onto stdout
  are covered by one regression job rather than closed one at a time.

## v1.8.0

- Add `scripts/install-php.bash`, a standalone installer for environments
  outside GitHub Actions (dev containers, Forge, raw shell). It resolves
  the channel pointer, downloads and checksum-verifies the binary, installs
  it onto `PATH`, and renders optional `--ini-values` into the binary's
  compiled-in ini scan dir (`/usr/local/etc/php/conf.d`), so directives
  apply without `PHP_INI_SCAN_DIR` plumbing. Fetch it together with its
  sibling `runtime-assets.bash` from the same ref.

- Extract the channel-pointer resolution and the `ini-values`
  parser/renderer from the composite action into shared functions in
  `scripts/runtime-assets.bash` (`php_ci_static_resolve_release_base`,
  `php_ci_static_render_ini_values`), used by both the action and the new
  installer. The parser was previously duplicated inside `action.yml`.
  Action behavior is unchanged; warnings and errors still surface as
  workflow annotations inside Actions and print as plain text elsewhere.

## v1.7.0

- Add a runtime asset cache to the root action. The action now resolves
  the concrete `php-X.Y.Z` release, downloads a fresh `SHA256SUMS`, and
  restores the PHP binary plus both coverage modules from the consuming
  repository's GitHub Actions cache when the cached files verify against
  that checksum. Cache misses download and verify the release assets,
  then save immediately with `actions/cache/save@v5`, so a seed job can
  populate fan-out jobs before the job ends. The root action now exposes
  `runtime-cache-hit` for diagnostics. Cache restore/save failures stay
  non-fatal, but now emit explicit warnings before falling back to
  release downloads.

- Publish `.zst` copies of the PHP binary and coverage modules for new
  immutable PHP releases. The action uses them automatically when `zstd`
  is available and falls back to raw assets for old raw-only releases or
  runners without `zstd`. Raw assets remain published for compatibility.

- Keep existing immutable PHP releases idempotent. Rebuilds of an
  already-published patch still require the original raw assets and
  `SHA256SUMS`, but missing `.zst` assets only warn because immutable
  releases cannot be amended after publish.

- Add deterministic Bash tests for the runtime asset helpers, covering
  raw downloads, `.zst` downloads, corrupt assets, missing checksum
  entries, and cache-ready verification.

## v1.6.1

- Resolve binaries through a channel pointer instead of the sliding
  `latest-8.x` releases. The organization now enforces immutable GitHub
  Releases, so the old model (overwrite the `latest-8.x` assets on every
  build) no longer works. Builds now publish one immutable release per
  PHP patch (`php-8.4.21`) and update a mutable per-series pointer on the
  `channels` branch. The action reads the pointer to find the current
  binary, and falls back to the frozen `latest-8.x` release if the
  pointer is unreachable.

  The channel only ever advances. A rebuild or re-run that produces an
  older patch leaves the pointer unchanged, so `@v1` consumers are never
  downgraded to an earlier PHP build.

  Backward-compatible. Consumers on `@v1` (root action or
  `setup-php-vendor`) need no changes, and the action's inputs are
  unchanged. Hand-rolled `latest-8.x` download URLs keep returning the
  last assets published before immutability. Switch them to the pointer
  (see the README "Manual install" section) to get fresh binaries.

## v1.5.2

- Style pass across the repo docs and comments. Straighten
  em dashes, drop prose semicolons, and cut filler words.
  The `ini-values` input description (shown in the Actions
  UI) is reworded into plain sentences. No functional change.

## v1.5.1

- Set `memory_limit=-1` as a baseline ini default in the composite
  action's scan dir. The static binary's compiled-in default is
  `memory_limit=128M` (the upstream `php.ini-*` template value, tuned
  for shared-hosting web SAPIs), but Ubuntu's php-cli ships
  `memory_limit=-1` and every realistic CI workload (PHPCS, PHPStan,
  PHPUnit on Laravel-sized codebases) exceeds 128M. The 128M default
  surfaced as PHPCS silently exiting 255 mid-run on consumers like
  `tightenco/duster`, which wraps PHPCS in `ob_start()`. The OOM fatal
  was buffered and never flushed, leaving CI logs cut off after the
  "Linting using PHP_CodeSniffer" banner with no visible error.

  The baseline ini is loaded first by alphabetical scan order
  (`00-ci-defaults.ini`), so user `ini-values` (`custom.ini`) and
  `coverage` (`coverage.ini`) still win. `ini-values: memory_limit=512M`
  keeps doing exactly what it always did. `PHP_INI_SCAN_DIR` is now
  exported on every run (previously only when `coverage` or
  `ini-values` was set). Non-breaking.

## v1.5.0

- Add sibling composite `publicala/php-ci-static/setup-php-vendor@v1`.
  One step that installs the static PHP CLI (via the root action) and
  restores a Composer vendor cache populated by an upstream seed job.
  Intended for fan-out CI topologies. One build job seeds `vendor/`
  once, many consumer jobs (lint, static analysis, tests) read it back
  without re-running `composer install`. Read-only by design. The
  caller saves the cache from the seed job using the exposed
  `cache-key` output, so producer and consumer keys cannot drift.

  Inputs: `php-version`, `coverage`, `ini-values` (all forwarded to
  the root action), `dependency-path` (multi-line glob list, default
  `composer.json` + `composer.lock`), `fail-on-cache-miss` (default
  `'true'`, a missing cache fails the step, pointing the operator at
  the seed job instead of producing a vendor-less binary later).

  Outputs: `cache-hit` (true on exact match) and `cache-key`
  (`composer-<runner.os>-php-<version>-<hash>`).

  Non-breaking. The root `publicala/php-ci-static@v1` action is
  unchanged.

## v1.4.0

- Add `ini-values` input. Pass comma- or newline-separated `key=value`
  pairs to set arbitrary php.ini directives (`memory_limit=512M,
  opcache.enable_cli=1`, etc.) without writing files into the
  action's internal scan dir. Mirrors `shivammathur/setup-php`'s
  `ini-values` shape, including quoted values for commas inside
  values (`disable_functions="exec,passthru"`). Also accepts the
  bare form (`disable_functions=exec,passthru`). The parser only
  treats a comma as a separator when it precedes a `<directive>=`,
  which setup-php itself does not. Composes with `coverage:` (both
  load from the same `PHP_INI_SCAN_DIR`). Directive names are
  validated, so a typo fails the step instead of producing a
  silently-ignored ini file. Non-breaking.

## v1.3.0

- Static PHP binaries now include `imagick`. This keeps Laravel CI jobs
  that require `ext-imagick` on the static PHP path instead of falling
  back to a container.

## v1.2.0

- Composer is now always installed. The `composer` input from
  v1.1.0 has been removed. Every realistic CI job needs composer
  (composer install, vendor/bin/*, ad-hoc `composer show`), and
  the download is ~2-3s. Gating it behind a knob was extra
  surface area for no benefit. Existing callers that still pass
  `composer: true` will see a one-time "Unexpected input"
  warning from GH Actions but otherwise keep working unchanged.

## v1.1.0

- Add `composer` input (default `false`). When `true`, the action
  downloads `composer-stable.phar` and puts `composer` on
  `PATH` alongside `php`. Replaces the 4-line inline curl recipe
  consumers (and the pla-stack audit) used to inject after the
  PHP install. Non-breaking.

## v1.0.0

First release of the composite action.

- `uses: publicala/php-ci-static@v1`: one step replaces 6-9
  lines of curl + SHA256 + chmod boilerplate per CI job.
- Inputs: `php-version` (8.3 | 8.4 | 8.5, required) and
  `coverage` (none | pcov | xdebug, default `none`).
- Coverage drivers are auto-loaded via `PHP_INI_SCAN_DIR` so
  subsequent `php` calls see them without `-d` flags.
- Hardened SHA256 verification. The check fails loudly if the
  asset line is missing from `SHA256SUMS` (the default
  `sha256sum -c --ignore-missing` would silently pass).
- Linux x86_64 only. The action fails fast on other OS / arch.

## Versioning

- `1.0.x`: bug fix only. Tag moves the sliding `v1`.
- `1.x.0`: backward-compatible input added. Tag moves `v1`.
- `2.0.0`: breaking input change. New sliding `v2`, `v1`
  frozen.
