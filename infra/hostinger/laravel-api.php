<?php

use Illuminate\Foundation\Application;
use Illuminate\Http\Request;

define('LARAVEL_START', microtime(true));

$backendDir = getenv('FAJR_BACKEND_PATH') ?: realpath(__DIR__ . '/../../../fajr/backend');
if ($backendDir === false || ! is_dir($backendDir)) {
    http_response_code(500);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode(['message' => 'Fajr backend directory not found.']);
    exit(1);
}

// Determine if the application is in maintenance mode...
if (file_exists($maintenance = $backendDir . '/storage/framework/maintenance.php')) {
    require $maintenance;
}

// Register the Composer autoloader...
require $backendDir . '/vendor/autoload.php';

// Bootstrap Laravel and handle the request...
/** @var Application $app */
$app = require_once $backendDir . '/bootstrap/app.php';

$app->handleRequest(Request::capture());
