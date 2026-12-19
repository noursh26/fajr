<?php

namespace App\Console\Commands;

use App\Models\CheckinWitness;
use App\Models\UserBiometric;
use Illuminate\Console\Command;

class PurgeEphemeralFaceProbesCommand extends Command
{
    protected $signature = 'fajr:purge-ephemeral-probes';

    protected $description = 'Privacy TTL purge: permanently wipe temporary encrypted same-day face probe blobs older than 24 hours.';

    public function handle(): int
    {
        $cutoff = now()->utc()->subHours(24);

        $purged = CheckinWitness::query()
            ->where(fn ($q) => $q->whereNotNull('face_probe_encrypted')->orWhereNotNull('face_probe_hash'))
            ->where('created_at', '<', $cutoff)
            ->update(['face_probe_encrypted' => null, 'face_probe_hash' => null]);

        UserBiometric::where('expires_at', '<=', now()->utc())->delete();
        UserBiometric::whereNotNull('guardian_encrypted_centroid_aes256gcm')
            ->where('guardian_verified_at', '<', $cutoff)->update(['guardian_encrypted_centroid_aes256gcm' => null, 'guardian_liveness_score' => null]);

        $this->info("Purged {$purged} ephemeral face probe blob(s) older than 24 hours.");

        return self::SUCCESS;
    }
}
