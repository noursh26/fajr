<?php

namespace App\Http\Controllers\Api\V1;

use App\Domain\Points\PointRuleEngine;
use App\Domain\Points\PointsLedgerService;
use App\Http\Controllers\Controller;
use App\Models\Campaign;
use App\Models\PointAdjustment;
use App\Models\PointRule;
use App\Models\StreakState;
use App\Models\User;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;

/**
 * Points control:
 *  - Super admin: rule editor (with live preview), daily cap, recalculation, bulk manual awards/deductions.
 *  - Supervisors (coordinators): quick +/- points for students of their own mosque, with a reason.
 *  - Students: "My points" — total, live streak, next reward, rules in plain Arabic and a full history.
 */
class PointsController extends Controller
{
    /** Max points a coordinator can give or take in one action (admins are unlimited within ±1000). */
    public const SUPERVISOR_MAX_PER_ACTION = 50;

    public function __construct(
        private readonly PointsLedgerService $ledger,
        private readonly PointRuleEngine $engine,
    ) {}

    private function assertSuperAdmin(Request $request): User
    {
        /** @var User $user */
        $user = $request->user();
        abort_unless($user && $user->role === User::ROLE_SUPER_ADMIN, 403, 'صلاحية السوبر أدمن مطلوبة.');

        return $user;
    }

    private function activeCampaign(): Campaign
    {
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();
        abort_unless($campaign, 404, 'لا توجد حملة نشطة حالياً.');

        return $campaign;
    }

    // ------------------------------------------------------------ admin: rules

    public function showRules(Request $request, Campaign $campaign): JsonResponse
    {
        $this->assertSuperAdmin($request);
        $configured = $campaign->pointRules()->exists();
        $rules = $this->ledger->rulesFor($campaign);

        return response()->json([
            'campaign' => $campaign->only(['id', 'name', 'points_base', 'points_early', 'daily_points_cap']),
            'is_default' => ! $configured,
            'daily_points_cap' => $campaign->daily_points_cap,
            'kinds' => [
                ['kind' => PointRule::KIND_COMPLETION, 'label' => 'نقاط ثابتة لكل حضور'],
                ['kind' => PointRule::KIND_EARLY_BONUS, 'label' => 'مكافأة التبكير'],
                ['kind' => PointRule::KIND_STREAK_BONUS, 'label' => 'مكافأة التتابع'],
                ['kind' => PointRule::KIND_ESCALATING, 'label' => 'نقاط متزايدة مع الاستمرار'],
            ],
            'rules' => array_map(fn ($r) => $this->presentRule($r), $rules),
            'preview' => $this->previewPayload($rules, $campaign->daily_points_cap),
        ]);
    }

    public function updateRules(Request $request, Campaign $campaign): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);
        $validated = $request->validate([
            'rules' => ['present', 'array', 'max:20'],
            'rules.*' => ['array'],
            'daily_points_cap' => ['nullable', 'integer', 'between:1,10000'],
            'recalculate' => ['sometimes', 'boolean'],
        ]);

        $normalised = $this->ledger->normaliseRules($validated['rules']);
        $this->ledger->saveRules($campaign, $normalised, $validated['daily_points_cap'] ?? null, $admin);

        $recalculated = null;
        if ($request->boolean('recalculate', true)) {
            $recalculated = $this->ledger->recalculateCampaign($campaign->fresh());
        }

        return response()->json([
            'saved' => true,
            'recalculated_students' => $recalculated,
            'rules' => array_map(fn ($r) => $this->presentRule($r), $this->ledger->rulesFor($campaign->fresh())),
        ]);
    }

    /** Preview unsaved rules on standard scenarios (perfect month, one missed day, early riser). */
    public function previewRules(Request $request, Campaign $campaign): JsonResponse
    {
        $this->assertSuperAdmin($request);
        $validated = $request->validate([
            'rules' => ['present', 'array', 'max:20'],
            'rules.*' => ['array'],
            'daily_points_cap' => ['nullable', 'integer', 'between:1,10000'],
            'pattern' => ['nullable', 'string', 'max:120', 'regex:/^[xef\-]+$/'],
        ]);

        $rules = $this->ledger->normaliseRules($validated['rules']);

        return response()->json($this->previewPayload($rules, $validated['daily_points_cap'] ?? null, $validated['pattern'] ?? null));
    }

    public function recalculate(Request $request, Campaign $campaign): JsonResponse
    {
        $this->assertSuperAdmin($request);

        return response()->json(['recalculated_students' => $this->ledger->recalculateCampaign($campaign)]);
    }

    // ------------------------------------------------------------ admin: manual adjustments

    public function listAdjustments(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);
        $query = PointAdjustment::query()
            ->with(['student:id,name,mosque_id', 'student.mosque:id,name', 'actor:id,name'])
            ->latest('id');
        if ($request->filled('student_id')) {
            $query->where('student_id', (int) $request->input('student_id'));
        }
        if ($request->filled('campaign_id')) {
            $query->where('campaign_id', (int) $request->input('campaign_id'));
        }

        return response()->json(['adjustments' => $query->limit(200)->get()]);
    }

    public function storeAdjustment(Request $request): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);
        $validated = $this->validateAdjustment($request, 1000);
        $campaign = isset($validated['campaign_id']) ? Campaign::findOrFail($validated['campaign_id']) : $this->activeCampaign();

        $created = $this->ledger->adjust(
            $campaign,
            $validated['student_ids'],
            (int) $validated['points'],
            $validated['category'],
            $validated['reason'],
            $admin,
        );

        return response()->json([
            'created' => count($created),
            'totals' => $this->totalsFor($campaign, $validated['student_ids']),
        ], 201);
    }

    public function destroyAdjustment(Request $request, PointAdjustment $adjustment): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);
        $this->ledger->revertAdjustment($adjustment, $admin);

        return response()->json(['reverted' => true]);
    }

    // ------------------------------------------------------------ supervisors (mobile)

    public function supervisorRoster(Request $request): JsonResponse
    {
        $actor = $this->assertSupervisor($request);
        $campaign = $this->activeCampaign();

        $students = User::query()
            ->where('mosque_id', $actor->mosque_id)
            ->where('status', 'active')
            ->where('role', User::ROLE_STUDENT)
            ->orderBy('name')
            ->get(['id', 'name', 'short_code', 'age_group']);
        $states = StreakState::query()
            ->where('campaign_id', $campaign->id)
            ->whereIn('student_id', $students->pluck('id'))
            ->get()
            ->keyBy('student_id');

        return response()->json([
            'campaign' => $campaign->only(['id', 'name']),
            'max_per_action' => self::SUPERVISOR_MAX_PER_ACTION,
            'categories' => $this->categoryLabels(),
            'students' => $students->map(fn (User $u) => [
                'id' => $u->id,
                'name' => $u->name,
                'short_code' => $u->short_code,
                'age_group' => $u->age_group,
                'total_points' => (int) ($states[$u->id]->total_points ?? 0),
                'current_streak' => (int) ($states[$u->id]->current_streak ?? 0),
            ])->values(),
        ]);
    }

    public function supervisorAdjust(Request $request): JsonResponse
    {
        $actor = $this->assertSupervisor($request);
        $validated = $this->validateAdjustment($request, self::SUPERVISOR_MAX_PER_ACTION);
        $campaign = $this->activeCampaign();

        if ($actor->role !== User::ROLE_SUPER_ADMIN) {
            $outside = User::query()
                ->whereIn('id', $validated['student_ids'])
                ->where(fn ($q) => $q->where('mosque_id', '!=', $actor->mosque_id)->orWhereNull('mosque_id'))
                ->exists();
            abort_if($outside, 403, 'يمكنك تعديل نقاط طلاب مسجدك فقط.');
        }

        $this->ledger->adjust(
            $campaign,
            $validated['student_ids'],
            (int) $validated['points'],
            $validated['category'],
            $validated['reason'],
            $actor,
        );

        return response()->json(['totals' => $this->totalsFor($campaign, $validated['student_ids'])], 201);
    }

    // ------------------------------------------------------------ students

    public function mySummary(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        $campaign = $this->activeCampaign();

        return response()->json($this->ledger->summaryFor($user, $campaign));
    }

    // ------------------------------------------------------------ helpers

    private function assertSupervisor(Request $request): User
    {
        /** @var User $user */
        $user = $request->user();
        abort_unless($user && in_array($user->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true), 403, 'هذه الميزة للمشرفين فقط.');

        return $user;
    }

    private function validateAdjustment(Request $request, int $maxAbs): array
    {
        $validated = $request->validate([
            'campaign_id' => ['nullable', 'integer', 'exists:campaigns,id'],
            'student_ids' => ['required', 'array', 'min:1', 'max:200'],
            'student_ids.*' => ['integer', 'distinct', 'exists:users,id'],
            'points' => ['required', 'integer', 'between:-'.$maxAbs.','.$maxAbs, 'not_in:0'],
            'category' => ['required', Rule::in(PointAdjustment::CATEGORIES)],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ], [
            'points.between' => 'الحد المسموح هو ±'.$maxAbs.' نقطة في المرة الواحدة.',
            'points.not_in' => 'اختر عدد نقاط غير صفري.',
            'reason.required' => 'اكتب سبباً واضحاً للتعديل.',
            'reason.min' => 'اكتب سبباً واضحاً للتعديل.',
        ]);
        $validated['student_ids'] = array_map('intval', $validated['student_ids']);

        return $validated;
    }

    /** @param list<int> $studentIds */
    private function totalsFor(Campaign $campaign, array $studentIds): array
    {
        return StreakState::query()
            ->where('campaign_id', $campaign->id)
            ->whereIn('student_id', $studentIds)
            ->get(['student_id', 'total_points', 'adjustment_points', 'checkin_points'])
            ->map(fn ($s) => [
                'student_id' => $s->student_id,
                'total_points' => (int) $s->total_points,
                'adjustment_points' => (int) $s->adjustment_points,
                'checkin_points' => (int) $s->checkin_points,
            ])->values()->all();
    }

    private function categoryLabels(): array
    {
        return [
            ['key' => 'encouragement', 'label' => 'تشجيع'],
            ['key' => 'helper', 'label' => 'مساعدة / أحضر صديقاً'],
            ['key' => 'competition', 'label' => 'مسابقة'],
            ['key' => 'behavior', 'label' => 'سلوك'],
            ['key' => 'correction', 'label' => 'تصحيح'],
        ];
    }

    private function presentRule(array $rule): array
    {
        return [
            'id' => $rule['id'] ?? null,
            'name' => $rule['name'],
            'kind' => $rule['kind'],
            'config' => $rule['config'],
            'is_active' => (bool) ($rule['is_active'] ?? true),
            'effective_from' => $rule['from'] ?? null,
            'effective_until' => $rule['until'] ?? null,
            'description' => $this->ledger->describe($rule),
        ];
    }

    private function previewPayload(array $rules, ?int $cap, ?string $customPattern = null): array
    {
        $scenarios = [
            'perfect' => ['label' => '30 يوماً متتالية', 'pattern' => str_repeat('x', 30)],
            'one_miss' => ['label' => 'غياب يوم واحد في المنتصف', 'pattern' => str_repeat('x', 14).'-'.str_repeat('x', 15)],
            'early_riser' => ['label' => 'حضور مبكر دائماً', 'pattern' => str_repeat('e', 30)],
            'excused' => ['label' => 'يوم عذر مقبول', 'pattern' => str_repeat('x', 14).'f'.str_repeat('x', 15)],
        ];
        if ($customPattern) {
            $scenarios['custom'] = ['label' => 'سيناريو مخصص', 'pattern' => $customPattern];
        }

        $out = [];
        foreach ($scenarios as $key => $sc) {
            $result = $this->engine->simulate($rules, $sc['pattern'], $cap);
            $running = 0;
            $out[$key] = [
                'label' => $sc['label'],
                'total' => $result['total'],
                'best_streak' => $result['best_streak'],
                'days' => array_map(function ($d) use (&$running) {
                    $running += $d['points'];

                    return ['points' => $d['points'], 'cumulative' => $running, 'streak' => $d['streak'], 'attended' => $d['attended'], 'frozen' => $d['frozen']];
                }, $result['days']),
            ];
        }

        return $out;
    }
}
