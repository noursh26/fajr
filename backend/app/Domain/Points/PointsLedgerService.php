<?php

namespace App\Domain\Points;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\PointAdjustment;
use App\Models\PointRule;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\User;
use App\Services\PostQuantumAuditService;
use Carbon\CarbonImmutable;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\ValidationException;

/**
 * Bridges the pure PointRuleEngine with the database:
 * the ledger is ALWAYS rebuilt from facts (approved check-ins + excused days + manual adjustments),
 * so changing a rule and pressing "recalculate" can never leave a student's total inconsistent.
 */
final class PointsLedgerService
{
    public function __construct(
        private readonly PointRuleEngine $engine,
        private readonly PostQuantumAuditService $audit,
    ) {}

    // ---------------------------------------------------------------- rules

    /**
     * Engine-shaped rules for a campaign. A campaign without configured rules keeps its
     * legacy behaviour: fixed `points_base` + `points_early` bonus.
     *
     * @return list<array>
     */
    public function rulesFor(Campaign $campaign): array
    {
        $rules = $campaign->pointRules()->get();
        if ($rules->isEmpty()) {
            return $this->defaultRules($campaign);
        }

        return $rules->map(fn (PointRule $r) => [
            'id' => $r->id,
            'key' => 'rule-'.$r->id,
            'name' => $r->name,
            'kind' => $r->kind,
            'config' => $r->config ?? [],
            'is_active' => (bool) $r->is_active,
            'from' => $r->effective_from?->toDateString(),
            'until' => $r->effective_until?->toDateString(),
        ])->values()->all();
    }

    /** @return list<array> */
    public function defaultRules(Campaign $campaign): array
    {
        $rules = [[
            'id' => null,
            'key' => 'default-base',
            'name' => 'حضور الفجر',
            'kind' => PointRule::KIND_COMPLETION,
            'config' => ['points' => (int) $campaign->points_base],
            'is_active' => true,
        ]];
        if ((int) $campaign->points_early > 0) {
            $rules[] = [
                'id' => null,
                'key' => 'default-early',
                'name' => 'التبكير',
                'kind' => PointRule::KIND_EARLY_BONUS,
                'config' => ['points' => (int) $campaign->points_early],
                'is_active' => true,
            ];
        }

        return $rules;
    }

    /**
     * Validate and normalise a rule set coming from the admin console.
     *
     * @param  list<array>  $input
     * @return list<array> normalised rules (engine shape, `key` = preview-<index>)
     */
    public function normaliseRules(array $input): array
    {
        $out = [];
        $errors = [];

        foreach (array_values($input) as $i => $rule) {
            $kind = $rule['kind'] ?? null;
            $name = trim((string) ($rule['name'] ?? ''));
            $c = is_array($rule['config'] ?? null) ? $rule['config'] : [];

            if (! in_array($kind, PointRule::KINDS, true)) {
                $errors["rules.$i.kind"] = 'نوع القاعدة غير معروف.';

                continue;
            }
            if ($name === '' || mb_strlen($name) > 80) {
                $errors["rules.$i.name"] = 'اسم القاعدة مطلوب (حتى 80 حرفاً).';
            }

            $int = fn (string $k, int $min, int $max, int $default = 0) => min($max, max($min, (int) ($c[$k] ?? $default)));

            $config = match ($kind) {
                PointRule::KIND_COMPLETION, PointRule::KIND_EARLY_BONUS => ['points' => $int('points', 0, 1000)],
                PointRule::KIND_STREAK_BONUS => [
                    'length' => $int('length', 1, 365, 7),
                    'points' => $int('points', 0, 5000),
                    'repeat' => (bool) ($c['repeat'] ?? false),
                ],
                PointRule::KIND_ESCALATING => [
                    'base' => $int('base', 0, 1000),
                    'step' => $int('step', 0, 1000, 1),
                    'max' => isset($c['max']) && $c['max'] !== null && $c['max'] !== '' ? $int('max', 0, 10000) : null,
                    'on_break' => in_array($c['on_break'] ?? 'reset', ['reset', 'percent', 'fixed', 'keep'], true) ? ($c['on_break'] ?? 'reset') : 'reset',
                    'break_value' => $int('break_value', 0, 1000),
                ],
            };

            if ($kind === PointRule::KIND_ESCALATING && $config['max'] !== null && $config['max'] < $config['base']) {
                $errors["rules.$i.config.max"] = 'الحد الأعلى يجب أن يكون أكبر من أو يساوي نقطة البداية.';
            }

            $from = $rule['effective_from'] ?? null;
            $until = $rule['effective_until'] ?? null;
            if ($from && $until && $until < $from) {
                $errors["rules.$i.effective_until"] = 'تاريخ النهاية قبل تاريخ البداية.';
            }

            $out[] = [
                'id' => isset($rule['id']) ? (int) $rule['id'] : null,
                'key' => 'preview-'.$i,
                'name' => $name,
                'kind' => $kind,
                'config' => $config,
                'is_active' => (bool) ($rule['is_active'] ?? true),
                'from' => $from ?: null,
                'until' => $until ?: null,
            ];
        }

        if (count($out) > 20) {
            $errors['rules'] = 'الحد الأقصى 20 قاعدة لكل حملة.';
        }
        if ($errors !== []) {
            throw ValidationException::withMessages($errors);
        }

        return $out;
    }

    /**
     * Replace the campaign's rule set atomically (ids of kept rules are preserved so history labels stay stable).
     *
     * @param  list<array>  $normalised
     */
    public function saveRules(Campaign $campaign, array $normalised, ?int $dailyCap, User $actor): void
    {
        DB::transaction(function () use ($campaign, $normalised, $dailyCap) {
            $keepIds = [];
            foreach ($normalised as $order => $rule) {
                $attrs = [
                    'name' => $rule['name'],
                    'kind' => $rule['kind'],
                    'config' => $rule['config'],
                    'is_active' => $rule['is_active'],
                    'sort_order' => $order,
                    'effective_from' => $rule['from'],
                    'effective_until' => $rule['until'],
                ];
                $existing = $rule['id'] ? $campaign->pointRules()->whereKey($rule['id'])->first() : null;
                if ($existing) {
                    $existing->update($attrs);
                    $keepIds[] = $existing->id;
                } else {
                    $keepIds[] = $campaign->pointRules()->create($attrs)->id;
                }
            }
            $campaign->pointRules()->whereNotIn('id', $keepIds)->delete();
            $campaign->daily_points_cap = $dailyCap;
            $campaign->save();
        });

        $this->audit->record(
            action: 'points_rules_updated',
            payload: [
                'campaign_id' => $campaign->id,
                'daily_points_cap' => $dailyCap,
                'rules' => array_map(fn ($r) => ['name' => $r['name'], 'kind' => $r['kind'], 'config' => $r['config'], 'is_active' => $r['is_active']], $normalised),
            ],
            actorId: $actor->id,
            mosqueId: null,
            subjectType: 'campaign',
            subjectId: $campaign->id,
            ipAddress: request()?->ip(),
        );
    }

    // ---------------------------------------------------------------- replay

    /**
     * Calendar days from the student's first approved Fajr up to `$until` (inclusive).
     *
     * @return list<array{date:string, attended:bool, early:bool, frozen:bool}>
     */
    public function buildDays(User $student, Campaign $campaign, ?string $until = null, ?Collection $approved = null): array
    {
        $approved ??= Checkin::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->where('status', Checkin::STATUS_APPROVED)
            ->where('is_test', false)
            ->orderBy('fajr_date')->orderByDesc('is_early')->orderBy('id')
            ->get(['id', 'fajr_date', 'is_early']);

        if ($approved->isEmpty()) {
            return [];
        }

        $byDate = [];
        foreach ($approved as $c) {
            $byDate[CarbonImmutable::parse($c->fajr_date)->toDateString()] ??= (bool) $c->is_early;
        }
        $frozen = StreakFreeze::query()
            ->where('student_id', $student->id)
            ->where('campaign_id', $campaign->id)
            ->where('status', 'approved')
            ->pluck('fajr_date')
            ->map(fn ($d) => CarbonImmutable::parse($d)->toDateString())
            ->flip()
            ->all();

        $start = CarbonImmutable::parse(array_key_first($byDate));
        $end = CarbonImmutable::parse($until ?? array_key_last($byDate));
        $lastApproved = CarbonImmutable::parse(array_key_last($byDate));
        if ($end->lessThan($lastApproved)) {
            $end = $lastApproved;
        }

        $days = [];
        for ($d = $start; $d->lessThanOrEqualTo($end); $d = $d->addDay()) {
            $key = $d->toDateString();
            $days[] = [
                'date' => $key,
                'attended' => array_key_exists($key, $byDate),
                'early' => $byDate[$key] ?? false,
                'frozen' => isset($frozen[$key]),
            ];
        }

        return $days;
    }

    /**
     * Rebuild one student's points from facts: every approved check-in gets its points + breakdown,
     * and the streak state is rewritten (check-in points + manual adjustments = total).
     */
    public function recalculateStudent(User $student, Campaign $campaign, ?array $rules = null): StreakState
    {
        $rules ??= $this->rulesFor($campaign);
        $approved = Checkin::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->where('status', Checkin::STATUS_APPROVED)
            ->where('is_test', false)
            ->orderBy('fajr_date')->orderByDesc('is_early')->orderBy('id')
            ->get();

        Checkin::where('campaign_id', $campaign->id)->where('student_id', $student->id)
            ->where(fn ($q) => $q->where('status', '!=', Checkin::STATUS_APPROVED)->orWhere('is_test', true))
            ->where(fn ($q) => $q->where('points_awarded', '!=', 0)->orWhereNotNull('points_breakdown'))
            ->update(['points_awarded' => 0, 'points_breakdown' => null]);
        $yesterday = CarbonImmutable::now($student->mosque?->timezone ?? 'Asia/Amman')->subDay()->toDateString();
        $days = $this->buildDays($student, $campaign, min($yesterday, $campaign->ends_at->toDateString()), $approved);
        $result = $this->engine->replay($days, $rules, $campaign->daily_points_cap);
        $byDate = collect($result['days'])->keyBy('date');

        foreach ($approved as $checkin) {
            $outcome = $byDate->pull(CarbonImmutable::parse($checkin->fajr_date)->toDateString());
            $points = (int) ($outcome['points'] ?? 0);
            $breakdown = $outcome['breakdown'] ?? [];
            if ((int) $checkin->points_awarded !== $points || $checkin->points_breakdown !== $breakdown) {
                $checkin->forceFill(['points_awarded' => $points, 'points_breakdown' => $breakdown])->saveQuietly();
            }
        }

        $adjustments = (int) PointAdjustment::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->sum('points');

        $state = StreakState::firstOrNew(['student_id' => $student->id, 'campaign_id' => $campaign->id]);
        $state->fill([
            'current_streak' => $result['streak'],
            'longest_streak' => $result['best_streak'],
            'checkin_points' => $result['total'],
            'adjustment_points' => $adjustments,
            'total_points' => max(0, $result['total'] + $adjustments),
            'approved_days' => $approved->unique('fajr_date')->count(),
            'early_count' => $approved->where('is_early', true)->unique('fajr_date')->count(),
            'last_approved_date' => $approved->last()?->fajr_date,
            'rule_state' => ['escalation' => $result['escalation'], 'bonus_paid' => $result['bonus_paid']],
        ]);
        $state->freezes_used_month ??= 0;
        $state->save();

        return $state;
    }

    /** Recalculate every student touched by the campaign. Returns the number of students rebuilt. */
    public function recalculateCampaign(Campaign $campaign): int
    {
        $rules = $this->rulesFor($campaign);
        $ids = Checkin::query()->where('campaign_id', $campaign->id)->where('status', Checkin::STATUS_APPROVED)->distinct()->pluck('student_id')
            ->merge(PointAdjustment::query()->where('campaign_id', $campaign->id)->distinct()->pluck('student_id'))
            ->merge(StreakState::query()->where('campaign_id', $campaign->id)->pluck('student_id'))
            ->unique()->values();

        $count = 0;
        User::query()->whereIn('id', $ids)->chunkById(200, function ($users) use ($campaign, $rules, &$count) {
            foreach ($users as $user) {
                $this->recalculateStudent($user, $campaign, $rules);
                $count++;
            }
        });

        return $count;
    }

    // ---------------------------------------------------------------- manual adjustments

    /**
     * Award (positive) or deduct (negative) points for one or many students, with a mandatory reason.
     *
     * @param  list<int>  $studentIds
     * @return list<PointAdjustment>
     */
    public function adjust(Campaign $campaign, array $studentIds, int $points, string $category, string $reason, User $actor): array
    {
        abort_unless($actor->role === User::ROLE_SUPER_ADMIN && $actor->status === 'active', 403);
        abort_unless(User::whereIn('id', $studentIds)->where('status', 'active')->where('role', User::ROLE_STUDENT)->count() === count($studentIds), 422);
        $created = [];
        DB::transaction(function () use ($campaign, $studentIds, $points, $category, $reason, $actor, &$created) {
            $students = User::query()->whereIn('id', $studentIds)->get();
            foreach ($students as $student) {
                $created[] = PointAdjustment::create([
                    'campaign_id' => $campaign->id,
                    'student_id' => $student->id,
                    'actor_id' => $actor->id,
                    'points' => $points,
                    'category' => $category,
                    'reason' => $reason,
                    'fajr_date' => CarbonImmutable::now($student->mosque?->timezone ?? 'Asia/Amman')->toDateString(),
                ]);
                $this->refreshTotals($student, $campaign);
            }
        });

        $this->audit->record(
            action: $points >= 0 ? 'points_awarded_manually' : 'points_deducted_manually',
            payload: [
                'campaign_id' => $campaign->id,
                'student_ids' => array_values($studentIds),
                'points' => $points,
                'category' => $category,
                'reason' => $reason,
            ],
            actorId: $actor->id,
            mosqueId: $actor->mosque_id,
            subjectType: 'point_adjustment',
            subjectId: $created[0]->id ?? null,
            ipAddress: request()?->ip(),
        );

        return $created;
    }

    public function revertAdjustment(PointAdjustment $adjustment, User $actor): void
    {
        $student = $adjustment->student;
        $campaign = $adjustment->campaign;
        $payload = $adjustment->only(['id', 'student_id', 'points', 'category', 'reason']);
        $adjustment->delete();
        if ($student && $campaign) {
            $this->refreshTotals($student, $campaign);
        }

        $this->audit->record(
            action: 'points_adjustment_reverted',
            payload: $payload,
            actorId: $actor->id,
            mosqueId: $actor->mosque_id,
            subjectType: 'point_adjustment',
            subjectId: $payload['id'],
            ipAddress: request()?->ip(),
        );
    }

    /** Cheap total refresh after an adjustment (check-in points untouched). */
    public function refreshTotals(User $student, Campaign $campaign): StreakState
    {
        $adjustments = (int) PointAdjustment::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->sum('points');

        $state = StreakState::firstOrNew(['student_id' => $student->id, 'campaign_id' => $campaign->id]);
        foreach (['current_streak', 'longest_streak', 'checkin_points', 'approved_days', 'early_count', 'freezes_used_month'] as $col) {
            $state->{$col} ??= 0;
        }
        $state->adjustment_points = $adjustments;
        $state->total_points = max(0, (int) $state->checkin_points + $adjustments);
        $state->save();

        return $state;
    }

    // ---------------------------------------------------------------- student view

    /**
     * Everything the student's "My points" screen needs, in one payload.
     */
    public function summaryFor(User $student, Campaign $campaign, ?CarbonImmutable $now = null): array
    {
        $tz = $student->mosque?->timezone ?? 'Asia/Amman';
        $now ??= CarbonImmutable::now($tz);
        $today = $now->toDateString();
        $yesterday = min($now->subDay()->toDateString(), $campaign->ends_at->toDateString());
        $rules = $this->rulesFor($campaign);

        $approved = Checkin::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->where('status', Checkin::STATUS_APPROVED)
            ->where('is_test', false)
            ->orderBy('fajr_date')->orderByDesc('is_early')->orderBy('id')
            ->get();
        $attendedToday = $approved->contains(fn ($c) => CarbonImmutable::parse($c->fajr_date)->toDateString() === $today);

        // Replay up to yesterday (today is still open) so the live streak drops to 0 after a missed day.
        $days = $this->buildDays($student, $campaign, $attendedToday ? $today : $yesterday, $approved);
        if (! $attendedToday) {
            $days = array_values(array_filter($days, fn ($d) => $d['date'] <= $yesterday));
        }
        $result = $this->engine->replay($days, $rules, $campaign->daily_points_cap);
        $streak = $result['streak'];

        $nextDate = $attendedToday ? $now->addDay()->toDateString() : $today;
        $potential = $this->engine->potential($days, $rules, $nextDate, false, $campaign->daily_points_cap);
        $milestone = $this->engine->nextMilestone($rules, $streak, $nextDate, $result['bonus_paid']);

        $state = StreakState::where('student_id', $student->id)->where('campaign_id', $campaign->id)->first();

        $history = $approved->sortByDesc('fajr_date')->take(40)->map(fn (Checkin $c) => [
            'type' => 'checkin',
            'date' => CarbonImmutable::parse($c->fajr_date)->toDateString(),
            'points' => (int) $c->points_awarded,
            'is_early' => (bool) $c->is_early,
            'breakdown' => $c->points_breakdown ?? [],
            'title' => 'حضور الفجر',
        ])->values();

        $adjustments = PointAdjustment::query()
            ->where('campaign_id', $campaign->id)
            ->where('student_id', $student->id)
            ->with('actor:id,name')
            ->latest('id')
            ->limit(40)
            ->get()
            ->map(fn (PointAdjustment $a) => [
                'type' => 'adjustment',
                'id' => $a->id,
                'date' => $a->fajr_date?->toDateString() ?? $a->created_at?->toDateString(),
                'points' => (int) $a->points,
                'category' => $a->category,
                'title' => $a->reason,
                'actor' => $a->actor?->name,
            ]);

        $timeline = $history->concat($adjustments)->sortByDesc('date')->values()->take(60)->all();

        return [
            'campaign' => ['id' => $campaign->id, 'name' => $campaign->name],
            'total_points' => (int) ($state->total_points ?? 0),
            'checkin_points' => (int) ($state->checkin_points ?? 0),
            'adjustment_points' => (int) ($state->adjustment_points ?? 0),
            'current_streak' => $streak,
            'longest_streak' => max((int) ($state->longest_streak ?? 0), $result['best_streak']),
            'approved_days' => $approved->unique('fajr_date')->count(),
            'attended_today' => $attendedToday,
            'next_potential' => $potential,
            'next_milestone' => $milestone,
            'hint' => $this->engine->hint($potential, $milestone, $attendedToday),
            'rules' => array_map(fn ($r) => [
                'name' => $r['name'],
                'kind' => $r['kind'],
                'description' => $this->describe($r),
            ], array_values(array_filter($rules, fn ($r) => $r['is_active'] ?? true))),
            'daily_points_cap' => $campaign->daily_points_cap,
            'timeline' => $timeline,
        ];
    }

    /** Plain-Arabic explanation of a rule for students and supervisors. */
    public function describe(array $rule): string
    {
        $c = $rule['config'] ?? [];

        return match ($rule['kind']) {
            PointRule::KIND_COMPLETION => ((int) ($c['points'] ?? 0)).' نقطة عن كل فجر تحضره',
            PointRule::KIND_EARLY_BONUS => ((int) ($c['points'] ?? 0)).' نقطة إضافية عند التبكير',
            PointRule::KIND_STREAK_BONUS => ($c['repeat'] ?? false)
                ? ((int) ($c['points'] ?? 0)).' نقطة مكافأة كل '.((int) ($c['length'] ?? 1)).' أيام متتالية'
                : ((int) ($c['points'] ?? 0)).' نقطة مكافأة عند إكمال '.((int) ($c['length'] ?? 1)).' أيام متتالية',
            PointRule::KIND_ESCALATING => sprintf(
                'تبدأ بـ %d نقطة وتزيد %d كل يوم متتالٍ%s — %s',
                (int) ($c['base'] ?? 0),
                (int) ($c['step'] ?? 0),
                isset($c['max']) && $c['max'] !== null ? ' حتى '.((int) $c['max']) : '',
                match ($c['on_break'] ?? 'reset') {
                    'keep' => 'ولا تنقص إذا غبت',
                    'percent' => 'وتنقص '.((int) ($c['break_value'] ?? 0)).'% إذا غبت',
                    'fixed' => 'وتنقص '.((int) ($c['break_value'] ?? 0)).' نقطة إذا غبت',
                    default => 'وتعود للبداية إذا غبت',
                },
            ),
            default => '',
        };
    }
}
