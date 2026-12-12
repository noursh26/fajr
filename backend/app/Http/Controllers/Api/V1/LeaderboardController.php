<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\Campaign;
use App\Services\LeaderboardService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class LeaderboardController extends Controller
{
    public function __construct(
        private readonly LeaderboardService $leaderboards,
    ) {}

    public function index(Request $request, string $scope): JsonResponse
    {
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->firstOrFail();

        return match ($scope) {
            'mosque' => response()->json([
                'scope' => 'mosque',
                'entries' => $this->public($this->leaderboards->getStudentLeaderboard(
                    $campaign,
                    $request->integer('mosque_id') ?: $request->user()?->mosque_id
                )),
            ]),
            'global' => response()->json([
                'scope' => 'global',
                'entries' => $this->public($this->leaderboards->getStudentLeaderboard($campaign, null)),
            ]),
            'mosques' => response()->json([
                'scope' => 'mosques',
                'entries' => $this->leaderboards->getMosqueLeaderboard($campaign),
            ]),
            default => response()->json(['message' => 'نطاق الصدارة غير صالح.'], 422),
        };
    }

    /**
     * Members see ranks and points, never each other's internal trust score (it would show
     * who is under review).
     *
     * @param  list<array<string, mixed>>  $entries
     * @return list<array<string, mixed>>
     */
    private function public(array $entries): array
    {
        return array_map(fn (array $e) => array_diff_key($e, ['trust_score' => true]), $entries);
    }
}
