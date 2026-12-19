<?php

// Store a consistent, private snapshot on the server before a schema change.
// Run with the staged application's config before putting the live app down.
use Illuminate\Contracts\Console\Kernel;
use Illuminate\Support\Facades\DB;
use Symfony\Component\Process\ExecutableFinder;
use Symfony\Component\Process\Process;

if (PHP_SAPI !== 'cli' || $argc !== 2 || ! is_dir($argv[1])) {
    exit(1);
}

umask(0077);
$base = dirname(__DIR__, 2).'/backend';
require $base.'/vendor/autoload.php';
$app = require $base.'/bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();

$migrator = app('migrator');
$files = $migrator->getMigrationFiles($base.'/database/migrations');
if ($migrator->repositoryExists() && ! array_diff(array_keys($files), $migrator->getRepository()->getRan())) {
    echo "[deploy] Schema is already current.\n";
    exit(0);
}

$connection = DB::connection();
if (! in_array($connection->getDriverName(), ['mysql', 'mariadb'], true)) {
    throw new RuntimeException('Unexpected production database driver.');
}
$finder = new ExecutableFinder;
$program = $finder->find('mariadb-dump') ?? $finder->find('mysqldump');
if (! $program) {
    throw new RuntimeException('No MySQL dump utility available. The live service was not changed.');
}

$path = realpath($argv[1]).'/before-migration.sql';
if (file_exists($path)) {
    throw new RuntimeException('A snapshot already exists for this release.');
}
$params = $connection->getConfig();
$command = [
    $program, '--no-defaults', '--single-transaction', '--quick', '--no-tablespaces',
    '--skip-lock-tables', '--hex-blob', '--user='.$params['username'],
    '--host='.$params['host'], '--port='.($params['port'] ?: 3306),
    '--result-file='.$path,
];
if (! empty($params['unix_socket'])) {
    $command[] = '--socket='.$params['unix_socket'];
}
$command[] = $connection->getDatabaseName();
$dump = new Process($command, null, ['MYSQL_PWD' => $params['password']]);
$dump->setTimeout(300);
$dump->run();
if (! $dump->isSuccessful() || ! is_file($path) || filesize($path) === 0) {
    throw new RuntimeException('Could not complete the database snapshot. Deployment stopped before maintenance.');
}
chmod($path, 0600);
echo "[deploy] Database snapshot completed outside the web root.\n";
