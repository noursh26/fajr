<?php

namespace App\Http\Controllers\Api\V1;

use App\Domain\Points\PointsLedgerService;

use App\Http\Controllers\Controller;
use App\Models\AuditChainEntry;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\MosqueQuorumRun;
use App\Models\StreakFreeze;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use App\Services\LeaderboardService;
use App\Services\PostQuantumAuditService;
use App\Services\PrayerTimeService;
use App\Services\ZeroTrustConsensusService;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;
use Symfony\Component\HttpFoundation\StreamedResponse;

class AdminDashboardController extends Controller
{
    public function __construct(
        private readonly PrayerTimeService $prayerTimes,
        private readonly PostQuantumAuditService $audit,
        private readonly ZeroTrustConsensusService $consensus,
        private readonly LeaderboardService $leaderboards,
    ) {}

    private function assertSuperAdmin(Request $request): User
    {
        /** @var User $user */
        $user = $request->user();
        abort_unless($user && $user->role === User::ROLE_SUPER_ADMIN, 403, 'صلاحية السوبر أدمن مطلوبة.');

        return $user;
    }

    public function overview(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();
        $today = CarbonImmutable::now('Asia/Amman')->toDateString();

        $totalMosques = Mosque::where('status', 'active')->count();
        $totalStudents = User::where('role', User::ROLE_STUDENT)->where('status', 'active')->count();
        $totalCoordinators = User::where('role', User::ROLE_COORDINATOR)->where('status', 'active')->count();
        $absoluteTrustedCount = User::where('is_absolute_trusted', true)->where('status', 'active')->count();

        $todayApproved = Checkin::whereDate('fajr_date', $today)->where('status', Checkin::STATUS_APPROVED)->count();
        $awaitingQuorum = Checkin::where('status', Checkin::STATUS_AWAITING_QUORUM)->count();
        $disputedCount = Checkin::where('status', Checkin::STATUS_DISPUTED)->count();
        $sybilRejectedTotal = (int) MosqueQuorumRun::sum('sybil_islands_rejected');

        $recentQuorums = MosqueQuorumRun::with('mosque:id,name,city')
            ->latest('fajr_date')
            ->limit(10)
            ->get();

        $recentTransparency = SupervisorTransparencyEvent::with([
            'mosque:id,name',
            'actor:id,name,trust_score,is_absolute_trusted',
            'student:id,name',
            'disputer:id,name',
        ])->latest('id')->limit(15)->get();

        $auditSummary = $this->audit->verifyChain(100);

        return response()->json([
            'campaign' => $campaign,
            'today' => $today,
            'metrics' => [
                'total_mosques' => $totalMosques,
                'total_students' => $totalStudents,
                'total_coordinators' => $totalCoordinators,
                'absolute_trusted_count' => $absoluteTrustedCount,
                'today_approved' => $todayApproved,
                'awaiting_quorum' => $awaitingQuorum,
                'disputed_count' => $disputedCount,
                'sybil_islands_rejected' => $sybilRejectedTotal,
            ],
            'pqc_audit_integrity' => $auditSummary,
            'recent_quorums' => $recentQuorums,
            'recent_transparency' => $recentTransparency,
            'mosque_leaderboard' => $campaign ? $this->leaderboards->getMosqueLeaderboard($campaign) : [],
        ]);
    }

    public function listMosques(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $mosques = Mosque::query()
            ->withCount([
                'users as students_count' => fn ($q) => $q->where('role', User::ROLE_STUDENT),
                'users as absolute_anchors_count' => fn ($q) => $q->where('is_absolute_trusted', true),
            ])
            ->orderBy('id')
            ->get()
            ->map(function (Mosque $m) {
                $today = CarbonImmutable::now($m->timezone ?: 'Asia/Amman')->toDateString();
                $window = $this->prayerTimes->getFajrWindowForDate($m, $today, 30);

                return array_merge($m->toArray(), [
                    'today_fajr_window' => [
                        'is_test' => $window['is_test'],
                        'adhan_local' => $window['adhan_local'],
                        'iqamah_local' => $window['iqamah_local'],
                        'window_closes_local' => $window['window_closes_local'],
                    ],
                ]);
            });

        return response()->json(['mosques' => $mosques]);
    }

    public function storeMosque(Request $request): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'name' => ['required', 'string', 'max:120'],
            'city' => ['required', 'string', 'max:80'],
            'country' => ['nullable', 'string', 'max:8'],
            'latitude' => ['required', 'numeric', 'between:-90,90'],
            'longitude' => ['required', 'numeric', 'between:-180,180'],
            'geofence_radius_m' => ['nullable', 'integer', 'between:30,500'],
            'timezone' => ['nullable', 'string', 'max:64'],
            'calc_method' => ['nullable', 'string', 'max:32'],
            'adhan_offset_min' => ['nullable', 'integer', 'between:-15,15'],
            'iqamah_offset_min' => ['nullable', 'integer', 'between:5,45'],
            'status' => ['nullable', 'in:active,inactive'],
        ]);

        $mosque = Mosque::create(array_filter($validated, fn ($v) => $v !== null));

        $this->audit->record(
            action: 'mosque_created',
            payload: $mosque->only(['id', 'name', 'city', 'latitude', 'longitude', 'iqamah_offset_min']),
            actorId: $admin->id,
            mosqueId: $mosque->id,
            subjectType: 'mosque',
            subjectId: $mosque->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['mosque' => $mosque], 201);
    }

    public function updateMosque(Request $request, Mosque $mosque): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'max:120'],
            'city' => ['sometimes', 'string', 'max:80'],
            'latitude' => ['sometimes', 'numeric', 'between:-90,90'],
            'longitude' => ['sometimes', 'numeric', 'between:-180,180'],
            'geofence_radius_m' => ['sometimes', 'integer', 'between:30,500'],
            'country' => ['sometimes', 'string', 'max:8'],
            'timezone' => ['sometimes', 'string', 'max:64'],
            'calc_method' => ['sometimes', 'string', 'max:32'],
            'adhan_offset_min' => ['sometimes', 'integer', 'between:-15,15'],
            'iqamah_offset_min' => ['sometimes', 'integer', 'between:5,45'],
            'status' => ['sometimes', 'in:active,inactive'],
        ]);

        $mosque->update($validated);

        $this->audit->record(
            action: 'mosque_updated',
            payload: ['mosque_id' => $mosque->id, 'changes' => $validated],
            actorId: $admin->id,
            mosqueId: $mosque->id,
            subjectType: 'mosque',
            subjectId: $mosque->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['mosque' => $mosque->fresh()]);
    }

    public function listCampaigns(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        return response()->json([
            'campaigns' => Campaign::query()->latest('id')->get(),
        ]);
    }

    public function updateCampaign(Request $request, Campaign $campaign): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'max:120'],
            'starts_at' => ['sometimes', 'date'],
            'ends_at' => ['sometimes', 'date'],
            'points_base' => ['sometimes', 'integer', 'between:1,100'],
            'points_early' => ['sometimes', 'integer', 'between:0,100'],
            'points_helper' => ['sometimes', 'integer', 'between:0,50'],
            'max_freezes_per_month' => ['sometimes', 'integer', 'between:0,10'],
            'quorum_min_devices' => ['sometimes', 'integer', 'between:2,10'],
            'checkin_window_minutes' => ['sometimes', 'integer', 'between:15,60'],
            'status' => ['sometimes', 'in:draft,active,archived'],
        ]);

        $campaign->update($validated);

        $this->audit->record(
            action: 'campaign_updated',
            payload: ['campaign_id' => $campaign->id, 'changes' => $validated],
            actorId: $admin->id,
            subjectType: 'campaign',
            subjectId: $campaign->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['campaign' => $campaign->fresh()]);
    }

    public function listStreakFreezes(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $freezes = StreakFreeze::query()
            ->with(['student:id,name,mosque_id,age_group', 'student.mosque:id,name', 'reviewer:id,name'])
            ->latest('id')
            ->limit(100)
            ->get();

        return response()->json(['freezes' => $freezes]);
    }

    public function decideStreakFreeze(Request $request, StreakFreeze $freeze): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'decision' => ['required', 'in:approved,rejected'],
        ]);

        $freeze->update([
            'status' => $validated['decision'],
            'reviewed_by' => $admin->id,
            'reviewed_at' => now()->utc(),
        ]);

        $this->audit->record(
            action: 'streak_freeze_'.$validated['decision'],
            payload: [
                'freeze_id' => $freeze->id,
                'student_id' => $freeze->student_id,
                'fajr_date' => $freeze->fajr_date,
                'reason' => $freeze->reason,
            ],
            actorId: $admin->id,
            mosqueId: $freeze->student?->mosque_id,
            subjectType: 'streak_freeze',
            subjectId: $freeze->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['freeze' => $freeze->fresh()]);
    }

    public function exportAttendanceCsv(Request $request): StreamedResponse
    {
        $this->assertSuperAdmin($request);

        $rows = Checkin::query()
            ->with(['student:id,name,short_code,age_group', 'checkedInMosque:id,name'])
            ->latest('fajr_date')
            ->limit(2000)
            ->get();

        return response()->streamDownload(function () use ($rows) {
            $out = fopen('php://output', 'w');
            // UTF-8 BOM for clean Arabic Excel display
            fwrite($out, "\xEF\xBB\xBF");
            fputcsv($out, ['التاريخ', 'الطالب', 'الكود', 'الفئة', 'المسجد', 'الطريقة', 'الثقة %', 'مبكر', 'النقاط', 'الحالة']);
            foreach ($rows as $r) {
                fputcsv($out, [
                    $r->fajr_date,
                    $r->student?->name ?? '',
                    $r->student?->short_code ?? '',
                    $r->student?->age_group ?? '',
                    $r->checkedInMosque?->name ?? '',
                    $r->primary_method,
                    round($r->confidence_score * 100),
                    $r->is_early ? 'نعم' : 'لا',
                    $r->points_awarded,
                    $r->status,
                ]);
            }
            fclose($out);
        }, 'fajr-attendance-'.now()->toDateString().'.csv', [
            'Content-Type' => 'text/csv; charset=UTF-8',
        ]);
    }

    public function listUsers(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $query = User::query()
            ->with(['mosque:id,name', 'trustOverrideActor:id,name'])
            ->withExists('biometric');

        if ($request->filled('mosque_id')) {
            $query->where('mosque_id', $request->integer('mosque_id'));
        }
        if ($request->filled('role')) {
            $query->where('role', $request->string('role'));
        }
        if ($request->filled('search')) {
            $s = trim((string) $request->string('search'));
            $query->where(fn ($q) => $q->where('name', 'like', "%{$s}%")->orWhere('short_code', 'like', "%{$s}%")->orWhere('username', 'like', "%{$s}%"));
        }

        $users = $query
            ->orderByDesc('is_absolute_trusted')
            ->orderByDesc('trust_score')
            ->limit(500)
            ->get()
            ->map(fn (User $u) => array_merge($u->toArray(), [
                'effective_trust_score' => $u->effectiveTrustScore(),
            ]));

        return response()->json(['users' => $users]);
    }

    public function storeUser(Request $request): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'name' => ['required', 'string', 'max:120'],
            'role' => ['required', 'in:coordinator,student'],
            'mosque_id' => ['required', 'integer', 'exists:mosques,id'],
            'username' => ['nullable', 'string', 'max:64', 'unique:users,username'],
            'short_code' => ['nullable', 'string', 'max:12'],
            'pin' => ['required', 'string', 'min:4', 'max:12'],
            'age_group' => ['required', 'in:child,middle,high,adult'],
            'has_phone' => ['boolean'],
            'guardian_phone' => ['nullable', 'string', 'max:32'],
        ]);

        $user = User::create([
            'name' => $validated['name'],
            'role' => $validated['role'],
            'mosque_id' => $validated['mosque_id'],
            'username' => $validated['username'] ?? ('u_'.strtolower(substr(bin2hex(random_bytes(4)), 0, 8))),
            'short_code' => $validated['short_code'] ?? str_pad((string) random_int(1000, 9999), 4, '0', STR_PAD_LEFT),
            'pin_hash' => Hash::make($validated['pin']),
            'age_group' => $validated['age_group'],
            'has_phone' => $validated['has_phone'] ?? true,
            'guardian_phone' => $validated['guardian_phone'] ?? null,
            'trust_score' => 0.1000, // Strict Zero-Trust starting score!
            'is_absolute_trusted' => false,
            'status' => 'active',
        ]);

        $this->audit->record(
            action: 'user_created',
            payload: $user->only(['id', 'name', 'role', 'mosque_id', 'age_group', 'has_phone']),
            actorId: $admin->id,
            mosqueId: $user->mosque_id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['user' => $user], 201);
    }

    /**
     * Super Admin Exclusive Tool:
     * Boost/Adjust a user's trust score OR add/remove a trusted supervisor from the Absolute Trust Whitelist (Root Anchor).
     */
    public function updateTrustOverride(Request $request, User $user): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'trust_score' => ['nullable', 'numeric', 'between:0,1'],
            'is_absolute_trusted' => ['nullable', 'boolean'],
            'clear_slash' => ['nullable', 'boolean'],
            'expires_at' => ['nullable', 'date', 'after:now'],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ]);

        $before = [
            'trust_score' => (float) $user->trust_score,
            'is_absolute_trusted' => (bool) $user->is_absolute_trusted,
            'slashed_until' => $user->slashed_until?->toIso8601String(),
        ];

        if (array_key_exists('trust_score', $validated) && $validated['trust_score'] !== null) {
            $user->trust_score = round((float) $validated['trust_score'], 4);
        }

        if (array_key_exists('is_absolute_trusted', $validated) && $validated['is_absolute_trusted'] !== null) {
            $user->is_absolute_trusted = (bool) $validated['is_absolute_trusted'];
            if ($user->is_absolute_trusted) {
                $user->trust_score = 1.0000;
            }
        }

        if (! empty($validated['clear_slash'])) {
            $user->slashed_until = null;
        }

        $user->trust_override_reason = $validated['reason'];
        $user->trust_override_by = $admin->id;
        $user->trust_override_expires_at = ! empty($validated['expires_at'])
            ? CarbonImmutable::parse($validated['expires_at'])->utc()
            : null;
        $user->save();

        $action = $before['is_absolute_trusted'] !== (bool) $user->is_absolute_trusted
            ? 'absolute_trust_toggle'
            : 'manual_trust_boost';

        $entry = $this->audit->record(
            action: $action,
            payload: [
                'target_user_id' => $user->id,
                'target_user_name' => $user->name,
                'before' => $before,
                'after' => [
                    'trust_score' => (float) $user->trust_score,
                    'is_absolute_trusted' => (bool) $user->is_absolute_trusted,
                    'expires_at' => $user->trust_override_expires_at?->toIso8601String(),
                ],
                'reason' => $validated['reason'],
            ],
            actorId: $admin->id,
            mosqueId: $user->mosque_id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        return response()->json([
            'user' => array_merge($user->fresh()->toArray(), [
                'effective_trust_score' => $user->effectiveTrustScore(),
            ]),
            'audit_entry_hash_sha3' => $entry->entry_hash_sha3,
            'pqc_alg' => $entry->pqc_alg,
        ]);
    }

    /**
     * Resolve a disputed supervisor check-in (approve or reject + slash offender!).
     */
    public function resolveDispute(Request $request, Checkin $checkin): JsonResponse
    {
        $admin = $this->assertSuperAdmin($request);

        $validated = $request->validate([
            'decision' => ['required', 'in:approve,reject_and_slash'],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ]);

        if ($validated['decision'] === 'approve') {
            $this->consensus->approveCheckinAndUpdateRewards($checkin, $checkin->campaign, false);
        } else {
            $checkin->update([
                'status' => Checkin::STATUS_REJECTED,
                'rejection_reason' => 'dispute_confirmed_absent',
            ]);
            if ($checkin->student && $checkin->campaign) {
                app(PointsLedgerService::class)->recalculateStudent($checkin->student, $checkin->campaign);
            }

            foreach ($checkin->witnesses()->with('witness')->get() as $w) {
                if ($w->witness) {
                    $this->consensus->slashUserTrust($w->witness, 'confirmed_false_vouch_dispute', $checkin->checked_in_mosque_id, $checkin->id);
                }
            }
        }

        $this->audit->record(
            action: 'dispute_resolved',
            payload: [
                'checkin_id' => $checkin->id,
                'decision' => $validated['decision'],
                'reason' => $validated['reason'],
            ],
            actorId: $admin->id,
            mosqueId: $checkin->checked_in_mosque_id,
            subjectType: 'checkin',
            subjectId: $checkin->id,
            ipAddress: $request->ip(),
        );

        return response()->json(['checkin' => $checkin->fresh()]);
    }

    public function listCheckins(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $query = Checkin::query()
            ->with([
                'student:id,name,age_group,short_code',
                'checkedInMosque:id,name',
                'witnesses.witness:id,name,trust_score,is_absolute_trusted',
            ])
            ->latest('id');

        if ($request->filled('status')) {
            $query->where('status', $request->string('status'));
        }
        if ($request->filled('mosque_id')) {
            $query->where('checked_in_mosque_id', $request->integer('mosque_id'));
        }
        if ($request->filled('student_id')) {
            $query->where('student_id', $request->integer('student_id'));
        }
        if ($request->filled('date')) {
            $query->whereDate('fajr_date', (string) $request->string('date'));
        }
        if ($request->boolean('only_test')) {
            $query->where('is_test', true);
        }

        return response()->json(['checkins' => $query->limit(300)->get()]);
    }

    public function studentLeaderboard(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();
        if (! $campaign) {
            return response()->json(['entries' => []]);
        }

        $mosqueId = $request->filled('mosque_id') ? $request->integer('mosque_id') : null;

        return response()->json([
            'entries' => $this->leaderboards->getStudentLeaderboard($campaign, $mosqueId, 50),
        ]);
    }

    public function auditChain(Request $request): JsonResponse
    {
        $this->assertSuperAdmin($request);

        $entries = AuditChainEntry::query()
            ->with(['actor:id,name,role', 'mosque:id,name'])
            ->latest('id')
            ->limit(100)
            ->get();

        $verification = $this->audit->verifyChain(200);

        return response()->json([
            'verification' => $verification,
            'entries' => $entries,
        ]);
    }
}
