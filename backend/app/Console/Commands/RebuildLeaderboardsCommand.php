<?php

namespace App\Console\Commands;

use App\Models\Campaign;
use App\Models\Mosque;
use App\Services\LeaderboardService;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\Cache;

class RebuildLeaderboardsCommand extends Command
{
    protected $signature = 'leaderboards:rebuild';

    protected $description = 'Rebuild all cached/Redis leaderboards cleanly from PostgreSQL/DB single source of truth.';

    public function handle(LeaderboardService $leaderboards): int
    {
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();
        if (! $campaign) {
            $this->warn('No active campaign found.');

            return self::SUCCESS;
        }

        $global = $leaderboards->getStudentLeaderboard($campaign, null, 100);
        $mosquesRank = $leaderboards->getMosqueLeaderboard($campaign);

        Cache::put("fajr:lb:{$campaign->id}:global", $global, now()->addHours(12));
        Cache::put("fajr:lb:{$campaign->id}:mosques", $mosquesRank, now()->addHours(12));

        $mosqueCount = 0;
        foreach (Mosque::where('status', 'active')->get() as $mosque) {
            $mBoard = $leaderboards->getStudentLeaderboard($campaign, $mosque->id, 100);
            Cache::put("fajr:lb:{$campaign->id}:mosque:{$mosque->id}", $mBoard, now()->addHours(12));
            $mosqueCount++;
        }

        $this->info("Rebuilt leaderboards from DB source of truth: global (" . count($global) . "), mosques ({$mosqueCount}).");

        return self::SUCCESS;
    }
}
