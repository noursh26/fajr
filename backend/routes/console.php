<?php

use App\Domain\Points\PointsLedgerService;
use App\Models\Campaign;
use App\Services\PostQuantumAuditService;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

// Privacy TTL: Wipe temporary same-day anti-face-swap probe vectors every 6 hours (>24h old)
Schedule::command('fajr:purge-ephemeral-probes')->everySixHours();

// Gradual Reputation: Gentle inactivity decay every Sunday (exempts Absolute-Trusted Root Anchors)
Schedule::command('fajr:apply-trust-decay')->weeklyOn(0, '03:00');

// Durability: Rebuild leaderboard cache from DB single source of truth daily after Fajr window
Schedule::command('leaderboards:rebuild')->dailyAt('07:30');

Artisan::command('fajr:reconcile-points', function (PointsLedgerService $ledger) {
    foreach (Campaign::where('status', 'active')->cursor() as $campaign) {
        $ledger->recalculateCampaign($campaign);
    }
})->dailyAt('00:10')->withoutOverlapping();

Artisan::command('fajr:verify-audit', function () {
    $result = app(PostQuantumAuditService::class)->verifyChain(PHP_INT_MAX);
    if (! $result['valid'] || ! $result['complete']) {
        throw new RuntimeException('Audit verification failed at entry '.($result['failed_entry_id'] ?? 'unknown'));
    }
})->dailyAt('02:00')->withoutOverlapping();
