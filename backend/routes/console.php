<?php

use Illuminate\Support\Facades\Schedule;

// Privacy TTL: Wipe temporary same-day anti-face-swap probe vectors every 6 hours (>24h old)
Schedule::command('fajr:purge-ephemeral-probes')->everySixHours();

// Gradual Reputation: Gentle inactivity decay every Sunday (exempts Absolute-Trusted Root Anchors)
Schedule::command('fajr:apply-trust-decay')->weeklyOn(0, '03:00');

// Durability: Rebuild leaderboard cache from DB single source of truth daily after Fajr window
Schedule::command('leaderboards:rebuild')->dailyAt('07:30');
