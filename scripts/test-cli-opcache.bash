#!/usr/bin/env bash
# Checks the cache that the action's cli-opcache input sets up, with the php on PATH.
# shellcheck disable=SC2016 # $argv belongs to PHP, not to the shell.
set -euo pipefail

fail() {
  echo "::error::$1"
  exit 1
}

work="$(mktemp -d)"
server=''
trap '[[ -z "$server" ]] || kill "$server"; rm -rf "$work"' EXIT

cat > "$work/cached.php" <<'PHP'
<?php
return 1;
PHP
# OPcache skips a file changed in the last 2 seconds.
touch -d '1 minute ago' "$work/cached.php"

cache_dir="$(php -r 'echo ini_get("opcache.file_cache");')"
[[ -d "$cache_dir" ]] || fail "opcache.file_cache names no directory: '$cache_dir'"

php -r 'include $argv[1];' "$work/cached.php"
[[ -n "$(find "$cache_dir" -path "*$work/cached.php.bin")" ]] || fail "the CLI did not cache $work/cached.php"

printf '<?php\nreturn 2;\n' > "$work/cached.php"
[[ "$(php -r 'echo include $argv[1];' "$work/cached.php")" == 2 ]] || fail "the CLI ran a stale copy of a changed file"

# A test runner's error handler sees a file's compile-time deprecations, both when
# PHP stores the file and when it comes from the cache.
echo '<?php function optional_first($a = 1, $b) {}' > "$work/deprecated.php"
touch -d '1 minute ago' "$work/deprecated.php"
echo '<?php set_error_handler(fn () => print "handled"); include $argv[1];' > "$work/handler.php"
for run in first second; do
  [[ "$(php "$work/handler.php" "$work/deprecated.php")" == handled ]] \
    || fail "the $run run hid a compile-time deprecation from the error handler"
done

[[ "$(php -d opcache.enable_cli=0 -r 'echo ini_get("opcache.enable_cli");')" == 0 ]] || fail "-d cannot turn the CLI cache off"

# A test suite includes the same files again for every test.
echo '<?php return fn (array $names) => array_map(fn ($name) => strtoupper($name), $names);' > "$work/repeated.php"
touch -d '1 minute ago' "$work/repeated.php"
growth="$(php -r 'include $argv[1]; $before = memory_get_usage(); for ($i = 0; $i < 1000; $i++) { include $argv[1]; } echo memory_get_usage() - $before;' "$work/repeated.php")"
(( growth < 100000 )) || fail "including one file 1000 times kept $growth bytes"

# The built-in web server does not read the CLI's settings.
echo '<?php echo PHP_SAPI, " ", ini_get("opcache.file_cache") ?: "none";' > "$work/router.php"
php -S 127.0.0.1:18099 "$work/router.php" >/dev/null 2>&1 &
server=$!
response="$(curl --retry 10 --retry-delay 1 --retry-connrefused -fsS http://127.0.0.1:18099)"
[[ "$response" == "cli-server none" ]] || fail "php -S must not use the CLI's file cache (got '$response')"

echo "CLI OPcache tests passed"
