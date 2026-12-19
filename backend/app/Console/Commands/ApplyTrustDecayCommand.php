<?php

namespace App\Console\Commands;

use App\Models\Checkin;
use App\Models\User;
use App\Services\PostQuantumAuditService;
use Illuminate\Console\Command;

class ApplyTrustDecayCommand extends Command
{
    protected $signature = 'fajr:apply-trust-decay';

    protected $description = 'Apply gentle inactivity trust decay (-0.02/week after 14 days absent), strictly exempting Absolute-Trusted Root Anchors.';

    public function handle(PostQuantumAuditService $audit): int
    {
        $cutoffDate = now('Asia/Amman')->subDays(14)->toDateString();

        $candidates = User::query()
            ->where('status', 'active')
            ->whereNot(fn ($q) => $q->absoluteNow())
            ->where('trust_score', '>', 0.10)
            ->whereIn('role', [User::ROLE_STUDENT, User::ROLE_COORDINATOR])
            ->get();

        $decayed = 0;

        foreach ($candidates as $user) {
            $hasRecentAttendance = Checkin::query()
                ->where('student_id', $user->id)
                ->where('status', Checkin::STATUS_APPROVED)->where('is_test', false)
                ->whereDate('fajr_date', '>=', $cutoffDate)
                ->exists();

            if (! $hasRecentAttendance) {
                $user->trust_score = max(0.10, round((float) $user->trust_score - 0.02, 4));
                $user->save();
                $decayed++;
            }
        }

        if ($decayed > 0) {
            $audit->record(
                action: 'scheduled_trust_decay',
                payload: ['decayed_users_count' => $decayed, 'cutoff_date' => $cutoffDate],
            );
        }

        $this->info("Trust decay applied to {$decayed} inactive user(s). Absolute-trusted anchors exempted.");

        return self::SUCCESS;
    }
}
