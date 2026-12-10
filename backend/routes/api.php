<?php

use App\Http\Controllers\Api\V1\AdminDashboardController;
use App\Http\Controllers\Api\V1\AuthController;
use App\Http\Controllers\Api\V1\LeaderboardController;
use App\Http\Controllers\Api\V1\OfflineSyncController;
use App\Http\Controllers\Api\V1\SupervisorController;
use Illuminate\Support\Facades\Route;

Route::prefix('v1')->group(function () {
    Route::get('/health', fn () => response()->json([
        'status' => 'ok',
        'service' => 'fajr-zero-trust-api',
        'pqc_audit' => 'ML-DSA-65 + SHA3-256',
        'server_utc_ms' => now()->utc()->getTimestampMs(),
    ]));

    Route::get('/auth/mosques', [AuthController::class, 'publicMosques'])->middleware('throttle:60,1');
    Route::post('/auth/register', [AuthController::class, 'register'])->middleware('throttle:10,1');
    Route::post('/auth/login', [AuthController::class, 'login'])->middleware('throttle:30,1');
    Route::post('/auth/face-login', [AuthController::class, 'faceLogin'])->middleware('throttle:15,1');

    Route::middleware('auth:sanctum')->group(function () {
        // Account & Biometrics (Unique Encrypted Face ID + Mandatory Store Delete)
        Route::post('/auth/biometric/enroll', [AuthController::class, 'enrollBiometric']);
        Route::post('/auth/identify-face', [AuthController::class, 'identifyFace'])->middleware('throttle:30,1');
        Route::delete('/account', [AuthController::class, 'deleteAccount']);

        // Offline-First Student & Peer Sync
        Route::get('/bootstrap/offline-pack', [OfflineSyncController::class, 'bootstrapOfflinePack']);
        Route::post('/sync/outbox', [OfflineSyncController::class, 'syncOutbox'])->middleware('app.check.risk');
        Route::get('/checkins/today-status', [OfflineSyncController::class, 'todayStatus']);
        Route::post('/streaks/freeze-request', [OfflineSyncController::class, 'requestStreakFreeze']);

        // Leaderboards (mosque | global | mosques)
        Route::get('/leaderboards/{scope}', [LeaderboardController::class, 'index']);

        // Supervisor Transparency & Co-Signing Quorum
        Route::get('/supervisor/transparency-feed', [SupervisorController::class, 'transparencyFeed']);
        Route::post('/supervisor/co-sign', [SupervisorController::class, 'coSign']);
        Route::post('/supervisor/dispute', [SupervisorController::class, 'dispute']);
    });

    // Hidden Super Admin Console API (Stealth Gate runs BEFORE auth:sanctum -> silent 404 without secret gate key!)
    Route::prefix('admin')->middleware(['admin.gate', 'auth:sanctum'])->group(function () {
        Route::get('/overview', [AdminDashboardController::class, 'overview']);
        Route::get('/mosques', [AdminDashboardController::class, 'listMosques']);
        Route::post('/mosques', [AdminDashboardController::class, 'storeMosque']);
        Route::patch('/mosques/{mosque}', [AdminDashboardController::class, 'updateMosque']);
        Route::get('/campaigns', [AdminDashboardController::class, 'listCampaigns']);
        Route::patch('/campaigns/{campaign}', [AdminDashboardController::class, 'updateCampaign']);
        Route::get('/streak-freezes', [AdminDashboardController::class, 'listStreakFreezes']);
        Route::post('/streak-freezes/{freeze}/decide', [AdminDashboardController::class, 'decideStreakFreeze']);
        Route::get('/export/attendance.csv', [AdminDashboardController::class, 'exportAttendanceCsv']);
        Route::get('/users', [AdminDashboardController::class, 'listUsers']);
        Route::post('/users', [AdminDashboardController::class, 'storeUser']);
        Route::post('/users/{user}/trust-override', [AdminDashboardController::class, 'updateTrustOverride']);
        Route::post('/checkins/{checkin}/resolve-dispute', [AdminDashboardController::class, 'resolveDispute']);
        Route::get('/checkins', [AdminDashboardController::class, 'listCheckins']);
        Route::get('/student-leaderboard', [AdminDashboardController::class, 'studentLeaderboard']);
        Route::get('/audit-chain', [AdminDashboardController::class, 'auditChain']);
    });
});
