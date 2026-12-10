<?php

namespace App\Console\Commands;

use App\Models\CheckinWitness;
use Illuminate\Console\Command;

class PurgeEphemeralFaceProbesCommand extends Command
{
    protected $signature = 'fajr:purge-ephemeral-probes';

    protected $description = 'Privacy TTL purge: permanently wipe temporary encrypted same-day face probe blobs older than 24 hours.';

    public function handle(): int
    {
        $cutoff = now()->utc()->subHours(24);

        $purged = CheckinWitness::query()
            ->whereNotNull('face_probe_encrypted')
            ->where('created_at', '<', $cutoff)
            ->update(['face_probe_encrypted' => null]);

        $this->info("Purged {$purged} ephemeral face probe blob(s) older than 24 hours.");

        return self::SUCCESS;
    }
}
