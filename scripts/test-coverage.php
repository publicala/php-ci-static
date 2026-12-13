<?php

$driver = $argv[1];

match ($driver) {
    'pcov' => pcov\start(),
    'xdebug' => xdebug_start_code_coverage(),
};

$line = __LINE__ + 1;
$version = phpversion($driver);

$coverage = match ($driver) {
    'pcov' => pcov\collect(),
    'xdebug' => xdebug_get_code_coverage(),
};

if (($coverage[__FILE__][$line] ?? null) !== 1) {
    fwrite(STDERR, "$driver did not record execution of line $line.\n");
    exit(1);
}

echo $driver, ' ', $version, " recorded coverage on PHP ", PHP_VERSION, ".\n";
