<?php

use App\Http\Controllers\Api\V1\AdminDashboardController;
use App\Http\Controllers\Api\V1\AdminManageController;
use App\Http\Controllers\Api\V1\AuthController;
use App\Http\Controllers\Api\V1\LeaderboardController;
use App\Http\Controllers\Api\V1\OfflineSyncController;
use App\Http\Controllers\Api\V1\PasskeyController;
use App\Http\Controllers\Api\V1\PointsController;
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
    Route::get('/auth/username-suggestion', [AuthController::class, 'usernameSuggestion'])->middleware('throttle:30,1');

    // One-tap passkey sign-in (device-bound Ed25519 key unlocked by the phone's biometrics)
    Route::post('/auth/passkey/options', [PasskeyController::class, 'loginOptions'])->middleware('throttle:30,1');
    Route::post('/auth/passkey/login', [PasskeyController::class, 'login'])->middleware('throttle:15,1');

    Route::middleware(['auth:sanctum', 'active'])->group(function () {
        // Account & Biometrics (Unique Encrypted Face ID + Mandatory Store Delete)
        Route::post('/auth/logout', [AuthController::class, 'logout']);
        Route::post('/auth/biometric/enroll', [AuthController::class, 'enrollBiometric']);
        Route::post('/auth/identify-face', [AuthController::class, 'identifyFace'])->middleware('throttle:30,1');
        Route::delete('/account', [AuthController::class, 'deleteAccount']);

        // Passkeys management
        Route::get('/auth/passkeys', [PasskeyController::class, 'index']);
        Route::post('/auth/passkeys/options', [PasskeyController::class, 'registrationOptions']);
        Route::post('/auth/passkeys', [PasskeyController::class, 'register']);
        Route::delete('/auth/passkeys/{passkey}', [PasskeyController::class, 'destroy']);

        // Points: student summary + supervisor quick awards
        Route::get('/points/me', [PointsController::class, 'mySummary']);
        Route::get('/supervisor/points/roster', [PointsController::class, 'supervisorRoster']);
        Route::post('/supervisor/points/adjust', [PointsController::class, 'supervisorAdjust'])->middleware('throttle:60,1');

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
    Route::prefix('admin')->middleware(['admin.gate', 'auth:sanctum', 'active'])->group(function () {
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

        // Full control: edit / delete anything, test mode
        Route::get('/mosques/{mosque}/impact', [AdminManageController::class, 'mosqueImpact']);
        Route::delete('/mosques/{mosque}', [AdminManageController::class, 'destroyMosque']);
        Route::post('/mosques/{mosque}/test-mode', [AdminManageController::class, 'startTestMode']);
        Route::delete('/mosques/{mosque}/test-mode', [AdminManageController::class, 'stopTestMode']);
        Route::delete('/mosques/{mosque}/test-checkins', [AdminManageController::class, 'purgeTestCheckins']);
        Route::get('/users/{user}', [AdminManageController::class, 'showUser']);
        Route::patch('/users/{user}', [AdminManageController::class, 'updateUser']);
        Route::delete('/users/{user}', [AdminManageController::class, 'destroyUser']);
        Route::delete('/users/{user}/biometric', [AdminManageController::class, 'clearBiometric']);
        Route::post('/users/{user}/revoke-sessions', [AdminManageController::class, 'revokeSessions']);
        Route::post('/me/password', [AdminManageController::class, 'changeOwnPassword']);
        Route::post('/campaigns', [AdminManageController::class, 'storeCampaign']);
        Route::delete('/campaigns/{campaign}', [AdminManageController::class, 'destroyCampaign']);
        Route::post('/checkins', [AdminManageController::class, 'storeCheckin']);
        Route::patch('/checkins/{checkin}', [AdminManageController::class, 'updateCheckin']);
        Route::delete('/checkins/{checkin}', [AdminManageController::class, 'destroyCheckin']);
        Route::delete('/streak-freezes/{freeze}', [AdminManageController::class, 'destroyStreakFreeze']);

        // Points control (rules engine + manual adjustments)
        Route::get('/campaigns/{campaign}/point-rules', [PointsController::class, 'showRules']);
        Route::put('/campaigns/{campaign}/point-rules', [PointsController::class, 'updateRules']);
        Route::post('/campaigns/{campaign}/point-rules/preview', [PointsController::class, 'previewRules']);
        Route::post('/campaigns/{campaign}/points/recalculate', [PointsController::class, 'recalculate']);
        Route::get('/point-adjustments', [PointsController::class, 'listAdjustments']);
        Route::post('/point-adjustments', [PointsController::class, 'storeAdjustment']);
        Route::delete('/point-adjustments/{adjustment}', [PointsController::class, 'destroyAdjustment']);
    });
});
