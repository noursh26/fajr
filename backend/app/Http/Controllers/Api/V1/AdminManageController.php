<?php

namespace App\Http\Controllers\Api\V1;

use App\Domain\Points\PointsLedgerService;
use App\Http\Controllers\Controller;
use App\Models\BleSighting;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\MosqueQuorumRun;
use App\Models\StreakFreeze;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use App\Models\UserBiometric;
use App\Models\UserPasskey;
use App\Services\PostQuantumAuditService;
use App\Services\PrayerTimeService;
use App\Support\LoginThrottle;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
use Illuminate\Validation\Rule;

/**
 * Full control for the super admin: every record the console shows can be edited or removed.
 *
 * Destructive actions always (1) report their impact first via the *impact* endpoints so the
 * console can show exactly what will happen, (2) run inside one transaction, (3) rebuild the
 * points of every student they touch, and (4) leave a signed entry in the audit chain.
 */
class AdminManageController extends Controller
{
    public function __construct(
        private readonly PostQuantumAuditService $audit,
        private readonly PointsLedgerService $ledger,
        private readonly PrayerTimeService $prayerTimes,
    ) {}

    private function admin(Request $request): User
    {
        /** @var User $user */
        $user = $request->user();
        abort_unless($user && $user->role === User::ROLE_SUPER_ADMIN, 403, 'صلاحية السوبر أدمن مطلوبة.');

        return $user;
    }

    private function activeCampaign(): ?Campaign
    {
        return Campaign::query()->where('status', 'active')->latest('id')->first();
    }

    /** Rebuild points for the given students in every campaign they have data in. */
    private function recalcStudents(iterable $studentIds): void
    {
        $ids = collect($studentIds)->filter()->unique()->values();
        if ($ids->isEmpty()) {
            return;
        }
        $campaigns = Campaign::query()->whereIn('status', ['active', 'draft'])->get();
        User::query()->whereIn('id', $ids)->get()->each(function (User $student) use ($campaigns) {
            foreach ($campaigns as $campaign) {
                $this->ledger->recalculateStudent($student, $campaign);
            }
        });
    }

    private function record(Request $request, User $admin, string $action, array $payload, ?int $mosqueId, string $subjectType, ?int $subjectId): void
    {
        $this->audit->record(
            action: $action,
            payload: $payload,
            actorId: $admin->id,
            mosqueId: $mosqueId,
            subjectType: $subjectType,
            subjectId: $subjectId,
            ipAddress: $request->ip(),
        );
    }

    // ================================================================ mosques

    /** What deleting this mosque would touch, so the console can show it before confirming. */
    public function mosqueImpact(Request $request, Mosque $mosque): JsonResponse
    {
        $this->admin($request);

        return response()->json([
            'mosque' => $mosque->only(['id', 'name', 'city']),
            'students' => $mosque->users()->where('role', User::ROLE_STUDENT)->count(),
            'coordinators' => $mosque->users()->where('role', User::ROLE_COORDINATOR)->count(),
            'checkins' => Checkin::query()->where(fn ($q) => $q->where('mosque_id', $mosque->id)->orWhere('checked_in_mosque_id', $mosque->id))->count(),
            'test_checkins' => Checkin::query()->where('checked_in_mosque_id', $mosque->id)->where('is_test', true)->count(),
            'other_mosques' => Mosque::query()->where('id', '!=', $mosque->id)->orderBy('name')->get(['id', 'name', 'city']),
        ]);
    }

    /**
     * Delete a mosque, even one with students. The admin chooses what happens to its people:
     * - move:     students + supervisors + their history move to another mosque;
     * - unassign: accounts stay (no mosque) and the mosque's check-ins are removed;
     * - delete:   accounts of this mosque are deleted with all their data.
     * The mosque's name must be typed back as confirmation.
     */
    public function destroyMosque(Request $request, Mosque $mosque): JsonResponse
    {
        $admin = $this->admin($request);

        $validated = $request->validate([
            'members' => ['required', 'in:move,unassign,delete'],
            'target_mosque_id' => ['required_if:members,move', 'nullable', 'integer', 'exists:mosques,id', Rule::notIn([$mosque->id])],
            'confirm_name' => ['required', 'string'],
        ], [
            'target_mosque_id.required_if' => 'اختر المسجد الذي سينتقل إليه الطلاب.',
            'target_mosque_id.not_in' => 'لا يمكن النقل إلى نفس المسجد.',
        ]);

        if (trim($validated['confirm_name']) !== trim($mosque->name)) {
            return response()->json(['message' => 'اسم التأكيد لا يطابق اسم المسجد.', 'errors' => ['confirm_name' => ['اكتب اسم المسجد كما هو للتأكيد.']]], 422);
        }

        $memberIds = $mosque->users()->where('role', '!=', User::ROLE_SUPER_ADMIN)->pluck('id');
        $affected = collect();
        $summary = ['members' => $memberIds->count(), 'mode' => $validated['members']];

        DB::transaction(function () use ($validated, $mosque, $memberIds, &$affected, $admin) {
            $affected = Checkin::query()
                ->where(fn ($q) => $q->where('mosque_id', $mosque->id)->orWhere('checked_in_mosque_id', $mosque->id))
                ->pluck('student_id');

            switch ($validated['members']) {
                case 'move':
                    $target = (int) $validated['target_mosque_id'];
                    User::query()->whereIn('id', $memberIds)->update(['mosque_id' => $target]);
                    Checkin::query()->where('mosque_id', $mosque->id)->update(['mosque_id' => $target]);
                    // Keep history: check-ins recorded inside the deleted mosque now belong to the target.
                    // A student who already has a record that day in the target keeps that one.
                    Checkin::query()->where('checked_in_mosque_id', $mosque->id)->get()->each(function (Checkin $c) use ($target) {
                        $clash = Checkin::query()
                            ->where('campaign_id', $c->campaign_id)->where('student_id', $c->student_id)
                            ->whereDate('fajr_date', $c->fajr_date)->where('prayer', $c->prayer)
                            ->where('id', '!=', $c->id)->exists();
                        $clash ? $c->delete() : $c->update(['checked_in_mosque_id' => $target]);
                    });
                    SupervisorTransparencyEvent::query()->where('mosque_id', $mosque->id)->update(['mosque_id' => $target]);
                    break;
                case 'unassign':
                    User::query()->whereIn('id', $memberIds)->update(['mosque_id' => null]);
                    break;
                case 'delete':
                    User::query()->whereIn('id', $memberIds)->where('id', '!=', $admin->id)->get()->each(fn (User $u) => $this->purgeUser($u));
                    break;
            }

            $mosque->delete();
        });

        if ($validated['members'] !== 'delete') {
            $this->recalcStudents($affected->merge($memberIds));
        }

        $this->record($request, $admin, 'mosque_deleted', $summary + ['mosque_id' => $mosque->id, 'name' => $mosque->name], null, 'mosque', $mosque->id);

        return response()->json(['deleted' => true] + $summary);
    }

    // ============================================================== test mode

    /** Open a practice window for this mosque starting now (no need to wait for Fajr). */
    public function startTestMode(Request $request, Mosque $mosque): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate(['minutes' => ['required', 'integer', 'between:5,240']]);

        $now = CarbonImmutable::now()->utc();
        $mosque->forceFill([
            'test_mode_started_at' => $now,
            'test_mode_until' => $now->addMinutes((int) $validated['minutes']),
        ])->save();

        $this->record($request, $admin, 'test_mode_started', ['mosque_id' => $mosque->id, 'minutes' => (int) $validated['minutes']], $mosque->id, 'mosque', $mosque->id);

        return response()->json(['mosque' => $this->mosquePayload($mosque->fresh())]);
    }

    /** Close the practice window; optionally wipe everything recorded during it. */
    public function stopTestMode(Request $request, Mosque $mosque): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate(['purge' => ['sometimes', 'boolean']]);

        $mosque->forceFill(['test_mode_started_at' => null, 'test_mode_until' => null])->save();
        $purged = ! empty($validated['purge']) ? $this->purgeTestData($mosque) : 0;

        $this->record($request, $admin, 'test_mode_stopped', ['mosque_id' => $mosque->id, 'purged_checkins' => $purged], $mosque->id, 'mosque', $mosque->id);

        return response()->json(['mosque' => $this->mosquePayload($mosque->fresh()), 'purged_checkins' => $purged]);
    }

    public function purgeTestCheckins(Request $request, Mosque $mosque): JsonResponse
    {
        $admin = $this->admin($request);
        $purged = $this->purgeTestData($mosque);
        $this->record($request, $admin, 'test_data_purged', ['mosque_id' => $mosque->id, 'purged_checkins' => $purged], $mosque->id, 'mosque', $mosque->id);

        return response()->json(['purged_checkins' => $purged]);
    }

    private function purgeTestData(Mosque $mosque): int
    {
        $tests = Checkin::query()->where('checked_in_mosque_id', $mosque->id)->where('is_test', true)->get(['id', 'student_id', 'fajr_date']);
        if ($tests->isEmpty()) {
            return 0;
        }
        $dates = $tests->map(fn ($c) => CarbonImmutable::parse($c->fajr_date)->toDateString())->unique()->values();

        DB::transaction(function () use ($tests, $mosque, $dates) {
            SupervisorTransparencyEvent::query()->whereIn('checkin_id', $tests->pluck('id'))->delete();
            Checkin::query()->whereIn('id', $tests->pluck('id'))->delete();
            // Sightings and quorum runs of a practice day only exist because of the practice.
            BleSighting::where('mosque_id', $mosque->id)->where('is_test', true)->delete();
            $realDates = Checkin::query()->where('checked_in_mosque_id', $mosque->id)->where('is_test', false)
                ->whereIn('fajr_date', $dates)->pluck('fajr_date')
                ->map(fn ($d) => CarbonImmutable::parse($d)->toDateString())->unique();
            $practiceOnly = $dates->diff($realDates)->values();
            if ($practiceOnly->isNotEmpty()) {
                BleSighting::query()->where('mosque_id', $mosque->id)->whereNull('campaign_id')->whereIn('fajr_date', $practiceOnly)->delete();
                MosqueQuorumRun::query()->where('mosque_id', $mosque->id)->whereIn('fajr_date', $practiceOnly)->delete();
            }
        });
        $this->recalcStudents($tests->pluck('student_id'));

        return $tests->count();
    }

    private function mosquePayload(Mosque $m): array
    {
        $today = CarbonImmutable::now($m->timezone ?: 'Asia/Amman')->toDateString();
        $window = $this->prayerTimes->getFajrWindowForDate($m, $today, $this->activeCampaign()?->checkin_window_minutes ?? 45);

        return array_merge($m->toArray(), [
            'today_fajr_window' => [
                'is_test' => $window['is_test'],
                'adhan_local' => $window['adhan_local'],
                'iqamah_local' => $window['iqamah_local'],
                'window_closes_local' => $window['window_closes_local'],
            ],
        ]);
    }

    // ================================================================= users

    /** Everything about one account, for the edit drawer. */
    public function showUser(Request $request, User $user): JsonResponse
    {
        $this->admin($request);
        $campaign = $this->activeCampaign();

        $user->load(['mosque:id,name', 'trustOverrideActor:id,name', 'biometric:id,user_id,biometric_uid,model_version,enrolled_at,guardian_name,guardian_verified_at']);

        return response()->json([
            'user' => array_merge($user->toArray(), [
                'effective_trust_score' => $user->effectiveTrustScore(),
                'has_password' => (bool) $user->password,
                'has_pin' => (bool) $user->pin_hash,
                'is_locked' => LoginThrottle::isLocked($user->id),
            ]),
            'devices' => $user->devices()->latest('id')->get(['id', 'device_uid', 'platform', 'sig_alg', 'is_active', 'last_synced_at', 'created_at']),
            'passkeys' => UserPasskey::query()->where('user_id', $user->id)->latest('id')->get(['id', 'label', 'device_uid', 'last_used_at', 'created_at']),
            'sessions' => $user->tokens()->count(),
            'points' => $campaign ? $this->ledger->summaryFor($user, $campaign) : null,
            'checkins' => Checkin::query()->where('student_id', $user->id)
                ->with('checkedInMosque:id,name')
                ->latest('fajr_date')->limit(60)
                ->get(['id', 'fajr_date', 'prayer', 'status', 'primary_method', 'is_early', 'is_test', 'points_awarded', 'checked_in_mosque_id', 'confidence_score']),
        ]);
    }

    public function updateUser(Request $request, User $user): JsonResponse
    {
        $admin = $this->admin($request);
        $isSelf = $user->id === $admin->id;

        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'min:2', 'max:120'],
            'username' => ['sometimes', 'nullable', 'string', 'min:3', 'max:40', 'regex:/^[a-z0-9._]+$/i', Rule::unique('users', 'username')->ignore($user->id)],
            'email' => ['sometimes', 'nullable', 'email', 'max:190', Rule::unique('users', 'email')->ignore($user->id)],
            'short_code' => ['sometimes', 'nullable', 'string', 'max:12'],
            'role' => ['sometimes', 'in:student,coordinator'],
            'mosque_id' => ['sometimes', 'nullable', 'integer', 'exists:mosques,id'],
            'age_group' => ['sometimes', 'in:child,middle,high,adult'],
            'has_phone' => ['sometimes', 'boolean'],
            'guardian_phone' => ['sometimes', 'nullable', 'string', 'max:32'],
            'status' => ['sometimes', 'in:active,suspended'],
            'pin' => ['sometimes', 'nullable', 'digits_between:4,6'],
            'password' => ['sometimes', 'nullable', 'string', 'min:10', 'max:128'],
        ], [
            'username.unique' => 'اسم المستخدم مستخدم مسبقاً.',
            'username.regex' => 'اسم المستخدم أحرف إنجليزية وأرقام ونقطة فقط.',
            'password.min' => 'كلمة المرور 10 أحرف على الأقل.',
            'pin.digits_between' => 'الرمز السري من 4 إلى 6 أرقام.',
        ]);

        abort_if($user->account_deleted_at !== null, 422, 'حساب محذوف.');
        abort_if($user->role === User::ROLE_SUPER_ADMIN && (isset($validated['password']) || isset($validated['pin'])), 422, 'استخدم صفحة تغيير كلمة المرور.');
        if ($isSelf && (isset($validated['role']) || (($validated['status'] ?? 'active') !== 'active'))) {
            return response()->json(['message' => 'لا يمكنك تغيير دورك أو تعطيل حسابك بنفسك.'], 422);
        }
        if ($user->role === User::ROLE_SUPER_ADMIN && isset($validated['role'])) {
            return response()->json(['message' => 'لا يمكن تغيير دور حساب السوبر أدمن.'], 422);
        }

        $before = $user->only(array_keys(array_diff_key($validated, ['pin' => 1, 'password' => 1])));
        $oldMosque = $user->mosque_id;

        foreach (['name', 'username', 'email', 'short_code', 'role', 'mosque_id', 'age_group', 'has_phone', 'guardian_phone', 'status'] as $field) {
            if (array_key_exists($field, $validated)) {
                $user->{$field} = $field === 'username' && $validated[$field] ? strtolower(trim($validated[$field])) : $validated[$field];
            }
        }
        if (! empty($validated['pin'])) {
            $user->pin_hash = Hash::make($validated['pin']);
            LoginThrottle::clear($user->id);
        }
        if (! empty($validated['password'])) {
            $user->password = $validated['password'];
            LoginThrottle::clear($user->id);
        }
        $user->save();

        // A suspended account, or one whose secret was reset, must sign in again everywhere.
        if ($user->wasChanged(['role', 'mosque_id']) || ($validated['status'] ?? null) === 'suspended' || (! $isSelf && (! empty($validated['pin']) || ! empty($validated['password'])))) {
            $user->tokens()->delete();
        }
        if (array_key_exists('mosque_id', $validated) && $oldMosque !== $user->mosque_id) {
            $this->recalcStudents([$user->id]);
        }

        $this->record($request, $admin, 'user_updated', [
            'user_id' => $user->id,
            'before' => $before,
            'changes' => array_diff_key($validated, ['pin' => 1, 'password' => 1]),
            'pin_reset' => ! empty($validated['pin']),
            'password_reset' => ! empty($validated['password']),
        ], $user->mosque_id, 'user', $user->id);

        return response()->json(['user' => array_merge($user->fresh(['mosque:id,name'])->toArray(), [
            'effective_trust_score' => $user->effectiveTrustScore(),
        ])]);
    }

    /** Permanently delete an account and every record that belongs to it. */
    public function destroyUser(Request $request, User $user): JsonResponse
    {
        $admin = $this->admin($request);
        if ($user->id === $admin->id) {
            return response()->json(['message' => 'لا يمكنك حذف حسابك أثناء استخدامه.'], 422);
        }
        if ($user->role === User::ROLE_SUPER_ADMIN && User::query()->where('role', User::ROLE_SUPER_ADMIN)->count() <= 1) {
            return response()->json(['message' => 'لا يمكن حذف آخر حساب سوبر أدمن.'], 422);
        }

        $snapshot = $user->only(['id', 'name', 'username', 'role', 'mosque_id']);
        DB::transaction(fn () => $this->purgeUser($user));
        $this->record($request, $admin, 'user_deleted_by_admin', $snapshot, $snapshot['mosque_id'], 'user', $snapshot['id']);

        return response()->json(['deleted' => true]);
    }

    private function purgeUser(User $user): void
    {
        // Check-ins this account witnessed lose that witness; re-evaluation happens on next sync.
        $user->tokens()->delete();
        UserPasskey::query()->where('user_id', $user->id)->delete();
        $user->delete(); // FK cascades: check-ins, witnesses, devices, biometrics, streaks, freezes, adjustments
    }

    /** Remove the stored face so the person can enrol again (e.g. after a bad first scan). */
    public function clearBiometric(Request $request, User $user): JsonResponse
    {
        $admin = $this->admin($request);
        $deleted = UserBiometric::query()->where('user_id', $user->id)->delete();
        $this->record($request, $admin, 'biometric_cleared_by_admin', ['user_id' => $user->id], $user->mosque_id, 'user', $user->id);

        return response()->json(['cleared' => $deleted > 0]);
    }

    /** Sign the account out everywhere: tokens, bound devices and passkeys. Also lifts a lockout. */
    public function revokeSessions(Request $request, User $user): JsonResponse
    {
        $admin = $this->admin($request);
        $tokens = $user->tokens()->where('id', '!=', optional($admin->currentAccessToken())->id ?? 0)->delete();
        $devices = $user->devices()->update(['is_active' => false]);
        $passkeys = UserPasskey::query()->where('user_id', $user->id)->delete();
        LoginThrottle::clear($user->id);

        $this->record($request, $admin, 'sessions_revoked_by_admin', ['user_id' => $user->id, 'tokens' => $tokens, 'devices' => $devices, 'passkeys' => $passkeys], $user->mosque_id, 'user', $user->id);

        return response()->json(['tokens' => $tokens, 'devices' => $devices, 'passkeys' => $passkeys]);
    }

    public function changeOwnPassword(Request $request): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate([
            'current_password' => ['required', 'string'],
            'new_password' => ['required', 'string', 'min:12', 'max:128', 'different:current_password'],
        ], ['new_password.min' => 'كلمة المرور الجديدة 12 حرفاً على الأقل.']);

        if (! $admin->password || ! Hash::check($validated['current_password'], $admin->password)) {
            return response()->json(['message' => 'كلمة المرور الحالية غير صحيحة.', 'errors' => ['current_password' => ['كلمة المرور الحالية غير صحيحة.']]], 422);
        }
        $admin->password = $validated['new_password'];
        $admin->save();
        $current = $admin->currentAccessToken();
        $admin->tokens()->when($current && isset($current->id), fn ($q) => $q->where('id', '!=', $current->id))->delete();
        $this->record($request, $admin, 'admin_password_changed', ['user_id' => $admin->id], null, 'user', $admin->id);

        return response()->json(['changed' => true]);
    }

    // ============================================================= campaigns

    public function storeCampaign(Request $request): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate([
            'name' => ['required', 'string', 'max:120'],
            'starts_at' => ['required', 'date'],
            'ends_at' => ['required', 'date', 'after_or_equal:starts_at'],
            'points_base' => ['sometimes', 'integer', 'between:1,100'],
            'points_early' => ['sometimes', 'integer', 'between:0,100'],
            'max_freezes_per_month' => ['sometimes', 'integer', 'between:0,10'],
            'checkin_window_minutes' => ['sometimes', 'integer', 'between:15,60'],
            'status' => ['sometimes', 'in:draft,active,archived'],
        ]);

        $campaign = DB::transaction(function () use ($validated) {
            if (($validated['status'] ?? 'draft') === 'active') {
                Campaign::query()->where('status', 'active')->update(['status' => 'archived']);
            }

            return Campaign::create($validated + [
                'slug' => (Str::slug(Str::ascii($validated['name'])) ?: 'campaign').'-'.Str::lower(Str::random(6)),
                'status' => 'draft',
                'enabled_prayers' => [PrayerTimeService::FAJR],
            ]);
        });

        $this->record($request, $admin, 'campaign_created', $campaign->only(['id', 'name', 'starts_at', 'ends_at', 'status']), null, 'campaign', $campaign->id);

        return response()->json(['campaign' => $campaign->fresh()], 201);
    }

    public function destroyCampaign(Request $request, Campaign $campaign): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate(['confirm_name' => ['required', 'string']]);
        if (trim($validated['confirm_name']) !== trim($campaign->name)) {
            return response()->json(['message' => 'اسم التأكيد لا يطابق اسم الحملة.', 'errors' => ['confirm_name' => ['اكتب اسم الحملة كما هو للتأكيد.']]], 422);
        }
        $snapshot = $campaign->only(['id', 'name', 'status']) + ['checkins' => $campaign->checkins()->count()];
        $campaign->delete(); // cascades check-ins, streaks, rules, adjustments, freezes
        $this->record($request, $admin, 'campaign_deleted', $snapshot, null, 'campaign', $snapshot['id']);

        return response()->json(['deleted' => true] + $snapshot);
    }

    // ============================================================== check-ins

    /** Record attendance by hand (e.g. phone was dead) — approved immediately as an admin decision. */
    public function storeCheckin(Request $request): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate([
            'student_id' => ['required', 'integer', 'exists:users,id'],
            'fajr_date' => ['required', 'date', 'before_or_equal:today'],
            'prayer' => ['sometimes', Rule::in(PrayerTimeService::PRAYERS)],
            'is_early' => ['sometimes', 'boolean'],
            'mosque_id' => ['sometimes', 'nullable', 'integer', 'exists:mosques,id'],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ]);

        $campaign = $this->activeCampaign();
        abort_unless($campaign, 422, 'لا توجد حملة نشطة.');
        $student = User::findOrFail($validated['student_id']);
        abort_unless($student->status === 'active' && $student->role === User::ROLE_STUDENT, 422, 'اختر طالبًا نشطًا.');
        $day = CarbonImmutable::parse($validated['fajr_date'])->toDateString();
        abort_unless($campaign->covers($day) && in_array($validated['prayer'] ?? PrayerTimeService::FAJR, $campaign->prayers(), true), 422, 'الصلاة أو التاريخ خارج نطاق الحملة.');
        $mosqueId = $validated['mosque_id'] ?? $student->mosque_id;
        abort_unless($mosqueId, 422, 'الطالب غير مرتبط بمسجد — اختر المسجد.');

        $checkin = Checkin::query()->updateOrCreate(
            [
                'campaign_id' => $campaign->id,
                'student_id' => $student->id,
                'fajr_date' => CarbonImmutable::parse($validated['fajr_date'])->toDateString(),
                'prayer' => $validated['prayer'] ?? PrayerTimeService::FAJR,
                'is_test' => false,
            ],
            [
                'mosque_id' => $student->mosque_id ?? $mosqueId,
                'checked_in_mosque_id' => $mosqueId,
                'primary_method' => 'manual_override',
                'status' => Checkin::STATUS_APPROVED,
                'rejection_reason' => null,
                'is_early' => (bool) ($validated['is_early'] ?? false),
                'confidence_score' => 1.0,
                'synced_at' => now()->utc(),
            ]
        );
        $this->ledger->recalculateStudent($student, $campaign);
        $this->record($request, $admin, 'checkin_added_by_admin', ['checkin_id' => $checkin->id, 'student_id' => $student->id, 'fajr_date' => $validated['fajr_date'], 'reason' => $validated['reason']], $mosqueId, 'checkin', $checkin->id);

        return response()->json(['checkin' => $checkin->fresh(['student:id,name', 'checkedInMosque:id,name'])], 201);
    }

    public function updateCheckin(Request $request, Checkin $checkin): JsonResponse
    {
        $admin = $this->admin($request);
        $validated = $request->validate([
            'status' => ['sometimes', Rule::in([Checkin::STATUS_APPROVED, Checkin::STATUS_REJECTED, Checkin::STATUS_PENDING_REVIEW, Checkin::STATUS_AWAITING_QUORUM])],
            'is_early' => ['sometimes', 'boolean'],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ]);
        abort_if($checkin->status === Checkin::STATUS_DISPUTED, 409, 'احسم الاعتراض أولاً.');
        $before = $checkin->only(['status', 'is_early']);
        $checkin->fill(array_intersect_key($validated, ['status' => 1, 'is_early' => 1]));
        if (($validated['status'] ?? null) === Checkin::STATUS_REJECTED) {
            $checkin->rejection_reason = 'admin_rejected';
        } elseif (isset($validated['status'])) {
            $checkin->rejection_reason = null;
        }
        $checkin->save();
        if ($checkin->student && $checkin->campaign) {
            $this->ledger->recalculateStudent($checkin->student, $checkin->campaign);
        }
        $this->record($request, $admin, 'checkin_updated_by_admin', ['checkin_id' => $checkin->id, 'before' => $before, 'after' => $checkin->only(['status', 'is_early']), 'reason' => $validated['reason']], $checkin->checked_in_mosque_id, 'checkin', $checkin->id);

        return response()->json(['checkin' => $checkin->fresh(['student:id,name', 'checkedInMosque:id,name'])]);
    }

    public function destroyCheckin(Request $request, Checkin $checkin): JsonResponse
    {
        $admin = $this->admin($request);
        $student = $checkin->student;
        $campaign = $checkin->campaign;
        $snapshot = $checkin->only(['id', 'student_id', 'fajr_date', 'status', 'checked_in_mosque_id']);
        SupervisorTransparencyEvent::query()->where('checkin_id', $checkin->id)->delete();
        $checkin->delete();
        if ($student && $campaign) {
            $this->ledger->recalculateStudent($student, $campaign);
        }
        $this->record($request, $admin, 'checkin_deleted_by_admin', $snapshot, $snapshot['checked_in_mosque_id'], 'checkin', $snapshot['id']);

        return response()->json(['deleted' => true]);
    }

    // ========================================================= streak freezes

    public function destroyStreakFreeze(Request $request, StreakFreeze $freeze): JsonResponse
    {
        $admin = $this->admin($request);
        $student = $freeze->student;
        $campaign = Campaign::find($freeze->campaign_id);
        $snapshot = $freeze->only(['id', 'student_id', 'fajr_date', 'status']);
        $freeze->delete();
        if ($student && $campaign) {
            $this->ledger->recalculateStudent($student, $campaign);
        }
        $this->record($request, $admin, 'streak_freeze_deleted', $snapshot, $student?->mosque_id, 'streak_freeze', $snapshot['id']);

        return response()->json(['deleted' => true]);
    }
}
