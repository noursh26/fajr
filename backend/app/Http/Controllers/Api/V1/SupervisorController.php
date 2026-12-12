<?php

namespace App\Http\Controllers\Api\V1;

use App\Domain\Points\PointsLedgerService;

use App\Http\Controllers\Controller;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use App\Services\PostQuantumAuditService;
use App\Services\ZeroTrustConsensusService;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class SupervisorController extends Controller
{
    public function __construct(
        private readonly ZeroTrustConsensusService $consensus,
        private readonly PostQuantumAuditService $audit,
    ) {}

    /**
     * Live Mosque Transparency Feed:
     * Every supervisor sees all direct high-trust check-ins & awaiting-quorum requests in their mosque.
     */
    public function transparencyFeed(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        // Supervisors only see their own mosque; only the super admin may look at another one.
        // Students never receive the feed (it names supervisors and their trust scores).
        if (! in_array($user->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true)) {
            return response()->json(['events' => [], 'awaiting_quorum' => []]);
        }
        $mosqueId = $user->role === User::ROLE_SUPER_ADMIN
            ? ($request->integer('mosque_id') ?: $user->mosque_id)
            : $user->mosque_id;

        if (! $mosqueId) {
            return response()->json(['events' => [], 'awaiting_quorum' => []]);
        }

        $events = SupervisorTransparencyEvent::query()
            ->where('mosque_id', $mosqueId)
            ->with(['actor:id,name,trust_score,is_absolute_trusted', 'student:id,name,age_group', 'disputer:id,name'])
            ->latest('id')
            ->limit(50)
            ->get();

        $awaitingQuorum = Checkin::query()
            ->where('checked_in_mosque_id', $mosqueId)
            ->where('status', Checkin::STATUS_AWAITING_QUORUM)
            ->with(['student:id,name,age_group,short_code', 'witnesses.witness:id,name,trust_score'])
            ->latest('id')
            ->limit(30)
            ->get();

        return response()->json([
            'events' => $events,
            'awaiting_quorum' => $awaitingQuorum,
        ]);
    }

    /**
     * Co-sign an `awaiting_quorum` check-in (for low-trust supervisors/coordinators).
     * HARD RULE: Only supervisors VERIFIED PRESENT in that mosque on that exact Fajr date can co-sign!
     */
    public function coSign(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();
        if (! in_array($actor->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true)) {
            return response()->json(['message' => 'هذه الصلاحية للمشرفين والمنسّقين فقط.'], 403);
        }

        $validated = $request->validate([
            'checkin_id' => ['required', 'integer', 'exists:checkins,id'],
        ]);

        $checkin = Checkin::with(['campaign', 'checkedInMosque', 'student'])->findOrFail($validated['checkin_id']);

        if ($actor->role !== User::ROLE_SUPER_ADMIN && $actor->mosque_id !== $checkin->checked_in_mosque_id) {
            return response()->json(['message' => 'يمكنك تأييد حضور طلاب مسجدك فقط.'], 403);
        }
        if (! in_array($checkin->status, [Checkin::STATUS_AWAITING_QUORUM, Checkin::STATUS_PENDING_REVIEW], true)) {
            return response()->json(['message' => 'هذا التسجيل لا ينتظر تأييداً.', 'code' => 'NOT_AWAITING_QUORUM'], 422);
        }
        if ($checkin->student_id === $actor->id) {
            return response()->json(['message' => 'لا يمكنك تأييد حضورك بنفسك.'], 422);
        }
        $fajrDate = CarbonImmutable::parse($checkin->fajr_date)->toDateString();

        // Enforce Hard Rule: Supervisor MUST have verified attendance in that mosque today!
        $presentToday = $actor->is_absolute_trusted
            || Checkin::query()
                ->where('student_id', $actor->id)
                ->where('checked_in_mosque_id', $checkin->checked_in_mosque_id)
                ->whereDate('fajr_date', $fajrDate)
                ->whereIn('status', [Checkin::STATUS_APPROVED, Checkin::STATUS_PROVISIONAL])
                ->exists();

        if (! $presentToday) {
            return response()->json([
                'message' => 'لا يمكن تأييد حضور طالب إلا للمشرفين الذين ثبت حضورهم فعلياً في المسجد في نفس اليوم.',
                'code' => 'SUPERVISOR_NOT_PRESENT_TODAY',
            ], 403);
        }

        CheckinWitness::updateOrCreate(
            [
                'checkin_id' => $checkin->id,
                'witness_user_id' => $actor->id,
            ],
            [
                'witness_trust_snapshot' => $actor->effectiveTrustScore(),
                'witness_is_absolute' => $actor->is_absolute_trusted,
                'witness_verified_present_today' => true,
                'captured_at_utc' => now()->utc(),
            ]
        );

        /** @var Campaign $campaign */
        $campaign = $checkin->campaign;
        /** @var Mosque $mosque */
        $mosque = $checkin->checkedInMosque;

        $updated = $this->consensus->evaluateWitnessCheckin($checkin, $campaign, $mosque, $fajrDate);

        return response()->json([
            'checkin_id' => $updated->id,
            'status' => $updated->status,
            'cumulative_witness_weight' => $updated->cumulative_witness_weight,
            'points_awarded' => $updated->points_awarded,
        ]);
    }

    /**
     * Transparent Dispute Flag: any supervisor can flag a colleague's direct check-in if the student wasn't present.
     */
    public function dispute(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();
        if (! in_array($actor->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true)) {
            return response()->json(['message' => 'غير مصرح.'], 403);
        }

        $validated = $request->validate([
            'transparency_event_id' => ['required', 'integer', 'exists:supervisor_transparency_events,id'],
            'reason' => ['required', 'string', 'min:4', 'max:300'],
        ]);

        $event = SupervisorTransparencyEvent::with('checkin')->findOrFail($validated['transparency_event_id']);
        if ($actor->role !== User::ROLE_SUPER_ADMIN && $actor->mosque_id !== $event->mosque_id) {
            return response()->json(['message' => 'يمكنك الاعتراض على تسجيلات مسجدك فقط.'], 403);
        }
        if ($event->actor_user_id === $actor->id) {
            return response()->json(['message' => 'لا يمكنك الاعتراض على تسجيلك الخاص.'], 422);
        }

        $event->update([
            'disputed_by' => $actor->id,
            'dispute_reason' => $validated['reason'],
            'disputed_at' => now()->utc(),
        ]);

        if ($event->checkin) {
            $event->checkin->update(['status' => Checkin::STATUS_DISPUTED]);
            // A disputed attendance no longer earns points until the admin resolves it.
            if ($event->checkin->student && $event->checkin->campaign) {
                app(PointsLedgerService::class)->recalculateStudent($event->checkin->student, $event->checkin->campaign);
            }
        }

        $this->audit->record(
            action: 'supervisor_dispute_flagged',
            payload: [
                'transparency_event_id' => $event->id,
                'checkin_id' => $event->checkin_id,
                'original_actor_id' => $event->actor_user_id,
                'reason' => $validated['reason'],
            ],
            actorId: $actor->id,
            mosqueId: $event->mosque_id,
            subjectType: 'checkin',
            subjectId: $event->checkin_id,
            ipAddress: $request->ip(),
        );

        return response()->json([
            'disputed' => true,
            'event' => $event->fresh(['actor:id,name', 'disputer:id,name', 'student:id,name']),
        ]);
    }
}
