<?php

use App\Http\Middleware\ConsoleSession;
use App\Http\Middleware\EnsureActiveUser;
use App\Http\Middleware\RequireCurrentApp;
use App\Http\Middleware\VerifyAdminGate;
use App\Http\Middleware\VerifyAppCheckRisk;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;
use Illuminate\Http\Request;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        $middleware->api(prepend: [
            ConsoleSession::class,
            VerifyAdminGate::class,
        ]);
        $middleware->alias([
            'app.check.risk' => VerifyAppCheckRisk::class,
            'admin.gate' => VerifyAdminGate::class,
            'active' => EnsureActiveUser::class,
            'current.app' => RequireCurrentApp::class,
        ]);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        $exceptions->shouldRenderJsonWhen(
            fn (Request $request) => $request->is('api/*') || $request->expectsJson(),
        );
    })->create();
