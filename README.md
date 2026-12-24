# php-ci-static

PHP runtime setup for PLA CI. The default installs a pre-built static PHP CLI from a verified Publica.la release. Controlled fallbacks validate PHP from an official container or install PHP from Homebrew on a native macOS job. Consumers use one internal `uses:` step in all three cases.

## Quick start

```yaml
- uses: publicala/php-ci-static@v1
  with:
    php-version: '8.6'
    coverage: pcov           # optional, default: none
```

The action resolves the current `8.6` binary release, restores the verified runtime assets from GitHub's cache when available, puts both `php` and `composer` on `PATH`, and (if `coverage` is set) auto-loads the coverage driver via `PHP_INI_SCAN_DIR` so subsequent `php` calls see it automatically.

## Runtime sources

`runtime: static` is the default. It supports PHP 8.3 through 8.6 on Linux x86_64. Use it for normal CI jobs.

`runtime: system` validates a PHP runtime that is already on `PATH` and installs Composer. Its main use is an official PHP container for compatibility checks that need an older PHP series:

```yaml
jobs:
  php-compatibility:
    runs-on: ubuntu-24.04
    container: php:7.4-cli
    steps:
      - uses: actions/checkout@v7
      - uses: publicala/php-ci-static@v1
        with:
          php-version: '7.4'
          runtime: system
```

`runtime: homebrew` installs the requested Homebrew PHP formula and Composer on a native macOS job. Use it when the job must produce or test a macOS artifact:

```yaml
jobs:
  macos-build:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v7
      - uses: publicala/php-ci-static@v1
        with:
          php-version: '8.6'
          runtime: homebrew
```

The `system` and `homebrew` sources support `coverage: none` and no custom `ini-values`. The static source remains the only source that manages coverage modules and PHP configuration.

## Development

```bash
npm install
npm test
npm run hooks:install
```

`npm test` runs the local tooling harness used in CI: Prettier for repo tooling files, `github-actionlint` for workflow files, and ShellCheck for embedded Bash in workflows and composite actions.

## Inputs

| Input | Required | Default | Accepted values |
| --- | --- | --- | --- |
| `php-version` | yes | n/a | Static: `8.3` through `8.6`. System: `7.4`, `8.1` through `8.6`. Homebrew: `8.1` through `8.6` |
| `runtime` | no | `static` | `static`, `system`, `homebrew` |
| `coverage` | no | `none` | `none`, `pcov`, `xdebug` |
| `ini-values` | no | `''` | Comma-separated `key=value` pairs |
| `cli-opcache` | no | `false` | `true`, `false`. See [OPcache for CLI processes](#opcache-for-cli-processes) |

When `coverage: xdebug`, the action sets `xdebug.mode=coverage` (mirroring `shivammathur/setup-php`). Override inline with `php -d xdebug.mode=...` for step-debugging or other modes.

The action also writes baseline directives into the scan dir on every run. Set the same directive in `ini-values` to override one, for example `memory_limit=512M` if you want a cap.

| Directive | Why |
| --- | --- |
| `memory_limit=-1` | The binary keeps PHP's 128M default. PHPCS, PHPStan and PHPUnit exceed it on a Laravel codebase. |
| `imagick.shutdown_sleep_count=0` | Imagick sleeps 10 ms at every PHP exit to let OpenMP threads stop. This build has no OpenMP, so an empty `php -r ''` takes 12 ms instead of 24 ms. |

### OPcache for CLI processes

Each PHP command compiles every file it loads. With `cli-opcache: true`, the first command stores the opcodes in OPcache's file cache and later ones, parallel test workers included, reuse them. Measured on a Laravel app with PHP 8.5:

| Command                                        | Without | With   |
| ---------------------------------------------- | ------- | ------ |
| `php artisan --version`                        | 160 ms  | 80 ms  |
| One Pest unit test file                        | 500 ms  | 353 ms |
| The full suite, `pest --parallel`, empty cache | 64 s    | 58 s   |

The first command that loads a file pays to optimize and store it (the first `artisan` took 395 ms), so a job that runs one command gains nothing. The input is off by default because it changes how PHP runs:

- The cache ignores compiler settings. A command that sets one with `-d` (`zend.assertions`, `short_open_tag`) also needs `-d opcache.enable_cli=0`, or it runs opcodes compiled with another value.
- PHP does not start when it cannot write the cache, which only the runner's user can. Leave the input off in a job that runs PHP as another user or in a read-only sandbox.
- Each process maps up to 128 MB of shared memory for the opcodes it loads, outside `memory_limit`. Once that is full, every further include of a file keeps a copy until the process exits. A suite that fills it needs a larger `opcache.memory_consumption`.
- It needs `runtime: static` and `coverage: none`. OPcache removes lines that pcov then reports as never run.
- It needs PHP 8.5 or later. Before that, OPcache hides a file's compile-time deprecations from `set_error_handler()` when it stores the file, so PHPUnit misses them.
- Changed files are compiled again. OPcache compares modification times to the second, so only a tool that rewrites a file and restores its old modification time leaves a stale copy.
- `php -S` and `artisan serve` keep their shared memory cache. The settings live in a `php-cli.ini` beside the binary, which PHP reads only for the CLI, and in place of any `php.ini`.

`ini-values: opcache.enable_cli=1` alone is slower than no OPcache: each process then optimizes all its files for a memory cache that no other process reads.

`ini-values` accepts php.ini directives, comma- or newline-separated. e.g. `memory_limit=512M, date.timezone=UTC`. Two ways to handle commas inside values: wrap the value in single or double quotes (`disable_functions="exec,passthru"`, matching `shivammathur/setup-php`), or rely on the smart-split fallback that treats a comma as a separator only when it precedes a `<directive>=` (so unquoted `disable_functions=exec,passthru` also works). Quote when the value contains `key=value`-shaped substrings (`error_log='/tmp/foo=bar.log'`). Composes with `coverage:` (both write into the same scan dir and load together).

Composer (stable) is always installed alongside `php`. It's a ~2-3s download and every realistic CI job needs it, so there's no opt-out.

The PHP binary and coverage modules are cached by concrete release tag and `SHA256SUMS` hash. The cache lives in the consuming repository's Actions cache, so one seed job can populate it for the fan-out jobs that follow. Cache misses download release assets with retries, verify them against a fresh checksum file, and save immediately after verification. Composer is not cached here because `composer-stable.phar` is a rolling download.

Output: `runtime-cache-hit` is the string `true` when the PHP runtime cache restored an exact match. Most consumers do not need it, but it is useful for CI diagnostics.

## Examples

### Default (no coverage, fastest)

The static binary covers the common Laravel CI workload: lint, phpstan, pint, tests against MySQL / Postgres / SQLite / Redis.

On a cold runtime cache, the action downloads the PHP binary plus both coverage modules so the same verified cache can serve later `pcov` and `xdebug` jobs. On a hit, `coverage: none` still avoids loading coverage extensions.

```yaml
- uses: publicala/php-ci-static@v1
  with:
    php-version: '8.4'

- run: composer install --no-progress
- run: vendor/bin/pest
```

### Coverage with pcov (recommended)

10-100× faster than xdebug.

```yaml
- uses: publicala/php-ci-static@v1
  with:
    php-version: '8.4'
    coverage: pcov

- run: vendor/bin/pest --coverage
```

### Coverage with xdebug

```yaml
- uses: publicala/php-ci-static@v1
  with:
    php-version: '8.4'
    coverage: xdebug

- run: vendor/bin/pest --coverage
```

For step-debugging, override the mode inline:

```yaml
- run: php -d xdebug.mode=debug,coverage vendor/bin/pest --coverage
```

### Custom php.ini directives

```yaml
- uses: publicala/php-ci-static@v1
  with:
    php-version: '8.4'
    ini-values: memory_limit=512M, date.timezone=UTC

- run: vendor/bin/phpstan analyse
```

The action writes a `custom.ini` into its scan dir and exports `PHP_INI_SCAN_DIR`, so subsequent `php` calls pick the values up without `-d` flags. Use this for tuning that applies to the whole job. Reach for `php -d key=value` for one-off overrides.

Values with commas can be passed either quoted (matches `shivammathur/setup-php`) or bare. The parser's smart split only treats a comma as a separator when it precedes `<directive>=`:

```yaml
ini-values: disable_functions="exec,passthru", memory_limit=512M
# equivalent to:
ini-values: disable_functions=exec,passthru, memory_limit=512M
```

For values that contain literal `key=value`-shaped substrings, quote them (or use YAML multiline `|`):

```yaml
ini-values: |
  memory_limit=512M
  error_log='/tmp/foo=bar.log'
```

## Sibling composite: `setup-php-vendor`

For fan-out CI topologies, where one build job seeds `vendor/` and many consumer jobs (lint, phpstan, tests) read it back, `publicala/php-ci-static/setup-php-vendor@v1` bundles the PHP install with a Composer vendor restore in one step:

```yaml
# Seed (build) job. The composite installs vendor/ on a miss, and the job
# saves it under the composite's resolved key.
build:
  runs-on: depot-ubuntu-24.04
  steps:
    - uses: actions/checkout@v6
    - id: setup
      uses: publicala/php-ci-static/setup-php-vendor@v1
      with:
        php-version: '8.4'
    - if: steps.setup.outputs.cache-hit != 'true'
      uses: actions/cache/save@v5
      with:
        path: vendor
        key: ${{ steps.setup.outputs.cache-key }}

# Consumer (fan-out) jobs install PHP and restore vendor in one step.
test:
  needs: build
  runs-on: depot-ubuntu-24.04
  steps:
    - uses: actions/checkout@v6
    - uses: publicala/php-ci-static/setup-php-vendor@v1
      with:
        php-version: '8.4'
        coverage: pcov
        ini-values: memory_limit=512M
    - run: vendor/bin/pest --coverage
```

Inputs: `php-version`, `coverage`, `ini-values`, `cli-opcache` (all forwarded to the root action), plus `dependency-path` (multi-line glob list, defaults to `composer.json` + `composer.lock`) and `fail-on-cache-miss`.

By default, a cache miss runs a Composer install, and the job fails only if that install cannot complete. A runner can report a miss for a key that other jobs of the same run restore, and the seed job fails on its own when it breaks. `fail-on-cache-miss` sets what a miss does:

| Value | On a miss |
| --- | --- |
| Unset (default) | Runs `composer install --no-scripts` from `composer.lock` at the workspace root, with a notice that names the key. Fails if `composer.lock` is missing or has no `packages`. |
| `'true'` | Fails the step. |
| `'false'` | Returns without installing, for jobs that run their own install. |

Private registries need credentials in every job that can miss, not only in the seed job. Set them as `COMPOSER_AUTH` on the composite step. `toJSON()` escapes each secret:

```yaml
- uses: publicala/php-ci-static/setup-php-vendor@v1
  env:
    COMPOSER_AUTH: '{"http-basic":{"composer.example.com":{"username":${{ toJSON(secrets.REGISTRY_USERNAME) }},"password":${{ toJSON(secrets.REGISTRY_PASSWORD) }}}}}'
  with:
    php-version: '8.4'
```

Outputs: `cache-hit` (true on exact match) and `cache-key` (`composer-<runner.os>-php-<version>-<hash>`). Reuse `cache-key` verbatim in the seed job's `actions/cache/save@v5` step. That's the contract that keeps producer and consumer keys from drifting.

The composite never saves the cache. Save policy (always, only on miss) belongs to the seed job. A job that needs another install policy, such as running Composer scripts, sets `fail-on-cache-miss: 'false'` and runs its own install.

The vendor action supports PHP 8.3 through 8.6 on Linux x86_64. It restores and installs `vendor/` at the workspace root. For non-root Composer setups, point `dependency-path` at the right files and set `fail-on-cache-miss: 'false'` to install in the right directory yourself.

## Why

Third-party GH Actions runners (Depot, Blacksmith, Namespace, BuildJet) get flagged as self-hosted, so `shivammathur/setup-php` falls back to a PPA install + apt dependency fetch + extension compile instead of the pre-built tarball it downloads on GH-hosted runners. A pre-built static binary skips that fallback entirely.

Install step, measured on Depot (`depot-ubuntu-24.04`), N=3 runs, variance ≤5s:

| Strategy                                      | Install step                 |
| --------------------------------------------- | ---------------------------- |
| GH-hosted `ubuntu-24.04` + `setup-php`        | ~6s (baseline)               |
| Depot `depot-ubuntu-24.04` + `setup-php`      | ~83s                         |
| Depot + `lorisleiva/laravel-docker` container | ~9s (+ ~35s cold image pull) |
| Depot + `php.new` static                      | ~5s (8.5-only at the time)   |
| **Depot + `publicala/php-ci-static`**         | **<1s**                      |

The slow path triggers whenever a runner reports `RUNNER_ENVIRONMENT=self-hosted`, which every third-party provider does even though their images mirror GitHub's own. Prior art, with the maintainer's rationale for not special-casing these runners: [`shivammathur/setup-php#1056`](https://github.com/shivammathur/setup-php/issues/1056).

## Available releases

Every build publishes one immutable release per PHP patch, tagged `php-<version>` (for example `php-8.4.21`). A second build of the same patch ships as `php-<version>-r<revision>` (`php-8.4.21-r1`). A mutable pointer on the `channels` branch records the newest release for each series, and the action reads it to resolve the right binary:

- `channels/8.3` points at the newest `php-8.3.*` release
- `channels/8.4` points at the newest `php-8.4.*` release
- `channels/8.5` points at the newest `php-8.5.*` release
- `channels/8.6` points at the newest `php-8.6.*` release

A pointer to a revision has two lines: the plain `php-<version>` release, then the revision. Action versions before v1.12.0 read the first line and accept only `php-<version>` tags, so a workflow that pins one keeps the first build.

The organization enforces immutable releases, so binaries can no longer be overwritten in place. Publishing each patch as its own immutable release (and sliding a tiny text pointer instead of the assets) keeps "latest" working while every published binary stays tamper-proof and verifiable. The action fails when it cannot read the pointer, so it never installs an older patch than the channel serves.

Each release publishes raw assets, zstd-compressed copies, and a checksum file:

- `php-linux-x86_64`: static PHP CLI binary, all extensions baked in
- `pcov-linux-x86_64.so`: fast coverage driver, opt-in
- `xdebug-linux-x86_64.so`: xdebug Zend extension, opt-in
- `*.zst`: compressed copies of the three assets above, used automatically when `zstd` is available
- `SHA256SUMS`: checksums for raw and compressed assets

pcov and xdebug are shared-only in static-php-cli, so they ship as separate `.so` files. Both are zero-cost when not loaded.

Older immutable `php-*` releases may be raw-only. The action checks `SHA256SUMS` before choosing the download path, so those releases keep working through the raw fallback.

## Extensions

### Baked in (39, all static)

```
apcu        bcmath      calendar    ctype       curl
dom         exif        fileinfo    filter      gd
gmp         iconv       imagick     intl        mbstring
mysqli      opcache     openssl     pcntl       pdo
pdo_mysql   pdo_pgsql   pdo_sqlite  pgsql       phar
posix       redis       session     simplexml   soap
sockets     sodium      sqlite3     tokenizer   xml
xmlreader   xmlwriter   zip         zlib
```

`imagick` draws SVG text with the runner's DejaVu Sans, which the action maps for ImageMagick through `MAGICK_CONFIGURE_PATH`: the static build reads no fontconfig. A runner without that font, or any font `fc-match` names, gets a warning, and Imagick then fails on SVG text with `UnableToReadFont`.

`mbstring` includes Oniguruma for applications that use `mb_split`, `mb_ereg` or `mb_ereg_match`. PHP 8.6 emits a deprecation notice when you call these functions. The action leaves PHP's error reporting settings unchanged.

### Shared (downloaded separately)

```
pcov, xdebug
```

### PHP 8.6 extension versions

The PHP 8.6.0 binary uses these upstream revisions for compatibility with the PHP 8.6 APIs.

| Extension | Version | Loading |
| --- | --- | --- |
| APCu | [5.1.29-dev](https://github.com/krakjoe/apcu/commit/5f76aa6322da038885e4eeb2b59f9708a4266206) | Built in |
| Redis | [6.4.0RC3](https://github.com/phpredis/phpredis/releases/tag/6.4.0RC3) | Built in |
| PCOV | [1.0.13-dev](https://github.com/krakjoe/pcov/commit/3795c08561d69ca7f55f693492de59a65a6a182d) | `coverage: pcov` |
| Xdebug | [3.6.0alpha1](https://xdebug.org/updates#x_3_6_0alpha1) | `coverage: xdebug` |

The build verifies that both drivers record executed lines before publishing the release.

### What's intentionally not in here

- **node / npm / yarn**: use [`lorisleiva/laravel-docker`](https://github.com/lorisleiva/laravel-docker) when you need them in the same job.
- **mysql / postgres / redis client binaries**: same, use a container.
- **ghostscript, chromium**: system tools, out of scope for a static binary.

Three-tier strategy: static PHP for the common Laravel CI workload, [`lorisleiva/laravel-docker`](https://github.com/lorisleiva/laravel-docker) when a job needs a fuller toolchain (node, client binaries), and a custom container when it needs everything. Each job picks the lightest tier that covers it.

## Manual install (no GitHub Actions)

For Forge, dev containers, raw shell, or any non-Actions runner, `scripts/install-php.bash` runs the same resolve-verify-install recipe the action runs internally: it resolves the current release for your series from the `channels` pointer, downloads and checksum-verifies the binary, installs it onto `PATH`, and renders optional ini directives into the binary's compiled-in scan dir (`/usr/local/etc/php/conf.d`), so they apply to every later `php` call without `PHP_INI_SCAN_DIR`.

```bash
base=https://raw.githubusercontent.com/publicala/php-ci-static/v1/scripts
curl -fsSL -O "$base/runtime-assets.bash"
curl -fsSL -O "$base/install-php.bash"
bash install-php.bash --php-version 8.6 --ini-values 'memory_limit=512M, date.timezone=UTC'
php -v
```

The script sources its sibling `runtime-assets.bash`, so fetch both files from the same ref (or run it from a checkout). `--bin-dir` (default `/usr/local/bin`) and `--conf-dir` (default `/usr/local/etc/php/conf.d`) relocate the install; writing to the defaults needs root. `ini-values` accepts the same syntax as the action input.

The binary ships with the upstream `php.ini-*` `memory_limit=128M` default, tuned for shared-hosting web SAPIs and well under what PHPCS / PHPStan / PHPUnit need on a real Laravel codebase. Like the action, the script writes the [baseline directives](#inputs) into the scan dir on every run. The file rendered from `--ini-values` sorts later, so your values win.

To pin an exact patch instead of following the pointer, download from a specific release yourself, e.g. `https://github.com/publicala/php-ci-static/releases/download/php-8.4.21`, verifying against its `SHA256SUMS` (pipe the matching line into `sha256sum -c -`; `--ignore-missing` would exit 0 even if nothing matched).

For coverage, download the `.so` and load it via `-d`:

```bash
curl -fsSL -o pcov.so "$BASE/pcov-linux-x86_64.so"
php -d extension=$PWD/pcov.so -d pcov.enabled=1 vendor/bin/pest --coverage
```

```bash
curl -fsSL -o xdebug.so "$BASE/xdebug-linux-x86_64.so"
php -d zend_extension=$PWD/xdebug.so -d xdebug.mode=coverage vendor/bin/pest --coverage
```

## Versioning

The composite action follows semver-style sliding tags:

- `@v1`: sliding, moves forward with backward-compatible releases. Pin this for stability.
- `@v1.0.0`: immutable, pin by exact tag if you want zero drift.
- `@main`: dev branch, use only for testing in-flight changes.

Breaking input changes will ship as `@v2`. See [CHANGELOG.md](CHANGELOG.md).

The [CI workflow](.github/workflows/test-action.yml) publishes the action after all checks pass on `main`. The top `## vX.Y.Z` entry in `CHANGELOG.md` sets the immutable tag and release notes. The workflow moves the matching major tag to the same commit.

## Build

The [build workflow](.github/workflows/build.yml) checks php.net every four hours for the latest patch of each series from PHP 8.3 through 8.6. It builds unpublished patches on `depot-ubuntu-24.04-16`. Changes to the workflow, build plan or coverage test on `main` rebuild all series. Only `main` can publish an immutable release and advance `channels/<series>`.

A build under a published tag does not ship. To release a build change for the current patches, give them a revision in `php_ci_static_release_tag` (`scripts/build-plan.bash`). A revision keeps the extension versions of the first build, so pin them in the download step.

To test one series on a branch, run the following command. Omit `-f series=8.6` to build every series.

```bash
gh workflow run build.yml --ref "$(git branch --show-current)" -f series=8.6
```

When adding a series, publish and verify the binary and channel first. Then enable the series in the installer and action. The action tests download the published assets.

## Scope

The default static runtime supports PHP 8.3 through 8.6 on Linux x86_64. It uses NTS, enables JIT, and strips the binary. The system source supports PHP 7.4 or 8.1 through 8.6 when the exact requested series is already on `PATH`. The Homebrew source supports PHP 8.1 through 8.6 on macOS.

The CLI links its built-in extensions statically. It links glibc dynamically so PHP can load `xdebug.so` via `zend_extension` and `pcov.so` via `extension`. It needs glibc 2.31 or later (Ubuntu 20.04, Debian 11).
