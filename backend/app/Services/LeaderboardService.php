<?php

namespace App\Services;

use App\Models\Campaign;
use App\Models\Mosque;
use App\Models\StreakState;
use App\Models\User;
use Illuminate\Support\Facades\DB;

class LeaderboardService
{
    private const BAYESIAN_PRIOR_C = 10.0;

    /**
     * Student leaderboard for a single mosque or global campaign.
     * Deterministic tie-breakers: total_points -> early_count -> longest_streak -> oldest user ID.
     *
     * @return list<array<string, mixed>>
     */
    public function getStudentLeaderboard(Campaign $campaign, ?int $mosqueId = null, int $limit = 50): array
    {
        $query = StreakState::query()
            ->where('campaign_id', $campaign->id)->whereHas('student', fn ($q) => $q->where('role', User::ROLE_STUDENT)->where('status', 'active'))
            ->with(['student:id,name,mosque_id,age_group,status,trust_score,is_absolute_trusted,slashed_until,trust_override_expires_at,trust_override_score', 'student.mosque:id,name']);

        if ($mosqueId !== null) {
            $query->whereHas('student', fn ($q) => $q->where('mosque_id', $mosqueId));
        }

        $rows = $query
            ->orderByDesc('total_points')
            ->orderByDesc('early_count')
            ->orderByDesc('longest_streak')
            ->orderBy('student_id')
            ->limit($limit)
            ->get();

        $rank = 1;

        return $rows->map(function (StreakState $row) use (&$rank) {
            return [
                'rank' => $rank++,
                'student_id' => $row->student_id,
                'student_name' => $row->student?->name,
                'mosque_name' => $row->student?->mosque?->name,
                'age_group' => $row->student?->age_group,
                'total_points' => (int) $row->total_points,
                'current_streak' => (int) $row->current_streak,
                'longest_streak' => (int) $row->longest_streak,
                'early_count' => (int) $row->early_count,
                'approved_days' => (int) $row->approved_days,
                'trust_score' => $row->student ? $row->student->effectiveTrustScore() : 0.1,
            ];
        })->all();
    }

    /**
     * Fair Mosque Leaderboard using Bayesian Weighted Average so tiny mosques cannot game raw averages.
     *
     * @return list<array<string, mixed>>
     */
    public function getMosqueLeaderboard(Campaign $campaign): array
    {
        $mosques = Mosque::query()->where('status', 'active')->get();

        $studentCounts = User::query()
            ->where('role', User::ROLE_STUDENT)
            ->where('status', 'active')
            ->select('mosque_id', DB::raw('COUNT(*) as cnt'))
            ->groupBy('mosque_id')
            ->pluck('cnt', 'mosque_id');

        $attendanceSums = StreakState::query()
            ->where('streak_states.campaign_id', $campaign->id)
            ->join('users', 'users.id', '=', 'streak_states.student_id')->where('users.role', User::ROLE_STUDENT)->where('users.status', 'active')
            ->select('users.mosque_id', DB::raw('SUM(streak_states.approved_days) as days_sum'), DB::raw('SUM(streak_states.total_points) as points_sum'))
            ->groupBy('users.mosque_id')
            ->get()
            ->keyBy('mosque_id');

        $totalStudentsAll = max(1, (int) $studentCounts->sum());
        $totalDaysAll = (float) $attendanceSums->sum('days_sum');
        $globalAvgDays = $totalDaysAll / $totalStudentsAll;

        $scored = [];
        foreach ($mosques as $mosque) {
            $n = (int) ($studentCounts[$mosque->id] ?? 0);
            $daysSum = (float) ($attendanceSums[$mosque->id]->days_sum ?? 0);
            $pointsSum = (int) ($attendanceSums[$mosque->id]->points_sum ?? 0);
            $rawAvg = $n > 0 ? ($daysSum / $n) : 0.0;
            $bayesianScore = ($daysSum + (self::BAYESIAN_PRIOR_C * $globalAvgDays)) / ($n + self::BAYESIAN_PRIOR_C);

            $scored[] = [
                'mosque_id' => $mosque->id,
                'mosque_name' => $mosque->name,
                'city' => $mosque->city,
                'active_students' => $n,
                'total_approved_days' => (int) $daysSum,
                'total_points' => $pointsSum,
                'raw_avg_days' => round($rawAvg, 2),
                'bayesian_score' => round($bayesianScore, 4),
            ];
        }

        usort($scored, fn ($a, $b) => $b['bayesian_score'] <=> $a['bayesian_score']);

        foreach ($scored as $idx => &$item) {
            $item['rank'] = $idx + 1;
        }

        return $scored;
    }
}
