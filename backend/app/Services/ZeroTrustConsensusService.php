<?php

namespace App\Services;

use App\Domain\Points\PointsLedgerService;

use App\Models\BleSighting;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\MosqueQuorumRun;
use App\Models\StreakState;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\DB;

class ZeroTrustConsensusService
{
    public const MIN_RSSI_MOSQUE_HALL = -80;
    public const HIGH_TRUST_SUPERVISOR_THRESHOLD = 0.85;
    public const WITNESS_QUORUM_THRESHOLD = 1.00;
    public const FACE_MATCH_BONUS_WEIGHT = 0.60;
    public const PIN_BONUS_WEIGHT = 0.10;
    public const REPEAT_PAIR_PENALTY = 0.30;

    public function __construct(
        private readonly CryptoEnvelopeService $crypto,
        private readonly PostQuantumAuditService $audit,
        private readonly PushNotificationService $push,
        private readonly PointsLedgerService $points,
    ) {}

    /**
     * Recompute the decentralized Mutual BLE Sighting Graph, Sybil Island Isolation,
     * EigenTrust gradual updates, and Witness/Supervisor Quorum for a mosque on a given Fajr date.
     */
    public function recomputeMosqueQuorum(Mosque $mosque, Campaign $campaign, string $fajrDate): MosqueQuorumRun
    {
        return DB::transaction(function () use ($mosque, $campaign, $fajrDate) {
            // 1. Resolve raw BLE sighting tokens into user IDs via HMAC-SHA256 verification
            $sightings = BleSighting::query()
                ->where('mosque_id', $mosque->id)
                ->whereDate('fajr_date', $fajrDate)
                ->where('rssi', '>=', self::MIN_RSSI_MOSQUE_HALL)
                ->get();

            foreach ($sightings as $sighting) {
                if ($sighting->resolved_observed_user_id === null) {
                    $verified = $this->crypto->verifyBleUuid(
                        $sighting->observed_ephemeral_token,
                        $mosque->id,
                        (int) $sighting->time_slot
                    );
                    if ($verified['valid'] && ($verified['user_id'] ?? null) !== $sighting->observer_user_id) {
                        $sighting->resolved_observed_user_id = $verified['user_id'];
                        $sighting->save();
                    }
                }
            }

            // 2. Detect Bidirectional Mutual Sightings (A saw B AND B saw A within +/- 2 slots)
            $resolved = $sightings->filter(fn (BleSighting $s) => $s->resolved_observed_user_id !== null);
            $byPair = [];
            foreach ($resolved as $s) {
                $key = $s->observer_user_id.'->'.$s->resolved_observed_user_id;
                $byPair[$key][] = $s;
            }

            /** @var array<int, array<int, true>> $adjacency */
            $adjacency = [];

            foreach ($resolved as $s) {
                $reverseKey = $s->resolved_observed_user_id.'->'.$s->observer_user_id;
                $isMutual = false;
                if (isset($byPair[$reverseKey])) {
                    foreach ($byPair[$reverseKey] as $rev) {
                        if (abs((int) $rev->time_slot - (int) $s->time_slot) <= 2) {
                            $isMutual = true;
                            break;
                        }
                    }
                }

                if ($s->is_bidirectional !== $isMutual) {
                    $s->is_bidirectional = $isMutual;
                    $s->save();
                }

                if ($isMutual) {
                    $u = (int) $s->observer_user_id;
                    $v = (int) $s->resolved_observed_user_id;
                    $adjacency[$u][$v] = true;
                    $adjacency[$v][$u] = true;
                }
            }

            // Include self check-in nodes that synced for this mosque/day
            $dayCheckins = Checkin::query()
                ->where('campaign_id', $campaign->id)
                ->where('checked_in_mosque_id', $mosque->id)
                ->whereDate('fajr_date', $fajrDate)
                ->whereNotIn('status', [Checkin::STATUS_REJECTED, Checkin::STATUS_DISPUTED])
                ->with('student')
                ->get();

            foreach ($dayCheckins as $c) {
                if (! isset($adjacency[$c->student_id])) {
                    $adjacency[$c->student_id] = [];
                }
            }

            // 3. Connected Components (BFS) to separate Main Mosque Cluster from Sybil Islands
            $visited = [];
            $components = [];
            foreach (array_keys($adjacency) as $node) {
                if (isset($visited[$node])) {
                    continue;
                }
                $comp = [];
                $queue = [$node];
                $visited[$node] = true;
                while ($queue !== []) {
                    $curr = array_shift($queue);
                    $comp[] = $curr;
                    foreach (array_keys($adjacency[$curr]) as $neighbor) {
                        if (! isset($visited[$neighbor])) {
                            $visited[$neighbor] = true;
                            $queue[] = $neighbor;
                        }
                    }
                }
                $components[] = $comp;
            }

            $allUsers = User::query()
                ->whereIn('id', array_keys($adjacency))
                ->get()
                ->keyBy('id');

            // Score each component
            $scoredComponents = [];
            foreach ($components as $comp) {
                $trustSum = 0.0;
                $hasAbsolute = false;
                foreach ($comp as $uid) {
                    $u = $allUsers->get($uid);
                    if ($u) {
                        $trustSum += $u->effectiveTrustScore();
                        if ($u->is_absolute_trusted && ($u->trust_override_expires_at === null || $u->trust_override_expires_at->isFuture())) {
                            $hasAbsolute = true;
                        }
                    }
                }
                $scoredComponents[] = [
                    'users' => $comp,
                    'size' => count($comp),
                    'trust_sum' => round($trustSum, 4),
                    'has_absolute' => $hasAbsolute,
                    'rank_score' => ($hasAbsolute ? 1000.0 : 0.0) + ($trustSum * 10.0) + count($comp),
                ];
            }

            usort($scoredComponents, fn ($a, $b) => $b['rank_score'] <=> $a['rank_score']);

            $mainCluster = $scoredComponents[0] ?? [
                'users' => [],
                'size' => 0,
                'trust_sum' => 0.0,
                'has_absolute' => false,
            ];

            $minDevices = max(2, (int) $campaign->quorum_min_devices);
            $quorumValid = $mainCluster['has_absolute']
                || ($mainCluster['size'] >= $minDevices)
                || ($mainCluster['trust_sum'] >= 1.50 && $mainCluster['size'] >= 2);

            $status = 'insufficient';
            if ($mainCluster['has_absolute'] || ($mainCluster['size'] >= $minDevices && $mainCluster['trust_sum'] >= 1.0)) {
                $status = 'valid';
            } elseif ($mainCluster['size'] >= $minDevices) {
                $status = 'cold_start_valid';
            }

            // Detect Sybil Islands: secondary components with >=2 nodes disconnected from Main Cluster
            $sybilDetails = [];
            if ($quorumValid && count($scoredComponents) > 1) {
                for ($i = 1; $i < count($scoredComponents); $i++) {
                    $island = $scoredComponents[$i];
                    if ($island['size'] >= 2) {
                        $sybilDetails[] = [
                            'user_ids' => $island['users'],
                            'size' => $island['size'],
                            'trust_sum' => $island['trust_sum'],
                        ];
                    }
                }
            }

            $mainSet = array_flip($quorumValid ? $mainCluster['users'] : []);

            $run = MosqueQuorumRun::updateOrCreate(
                ['mosque_id' => $mosque->id, 'fajr_date' => $fajrDate],
                [
                    'main_cluster_size' => $quorumValid ? $mainCluster['size'] : 0,
                    'main_cluster_user_ids' => $quorumValid ? array_values($mainCluster['users']) : [],
                    'cumulative_trust' => $quorumValid ? $mainCluster['trust_sum'] : 0.0,
                    'has_absolute_anchor' => $quorumValid && $mainCluster['has_absolute'],
                    'sybil_islands_rejected' => count($sybilDetails),
                    'sybil_details_json' => $sybilDetails,
                    'status' => $status,
                    'computed_at' => now()->utc(),
                ]
            );

            // 4. Update all check-ins in this mosque for this Fajr date
            foreach ($dayCheckins as $checkin) {
                $inMain = isset($mainSet[$checkin->student_id]);
                $edges = isset($adjacency[$checkin->student_id]) ? count($adjacency[$checkin->student_id]) : 0;

                $checkin->in_main_cluster = $inMain;
                $checkin->peer_edge_count = $edges;

                // Direct BLE/QR Mesh check-in (student with phone)
                if (in_array($checkin->primary_method, ['ble_mesh', 'peer_qr'], true)) {
                    if ($inMain && ($edges >= 1 || ($checkin->student?->is_absolute_trusted ?? false))) {
                        $checkin->confidence_score = min(1.0, round(0.75 + min(0.25, $edges * 0.08), 4));
                        $this->approveCheckinAndUpdateRewards($checkin, $campaign, true);
                    } elseif ($quorumValid && $edges >= 1 && ! $inMain) {
                        // Isolated Sybil island disconnected from valid mosque quorum!
                        $checkin->status = Checkin::STATUS_REJECTED;
                        $checkin->confidence_score = 0.0;
                        $checkin->rejection_reason = 'isolated_sybil_cluster';
                        $checkin->save();
                        if ($checkin->student) {
                            $this->slashUserTrust($checkin->student, 'isolated_sybil_cluster', $mosque->id, $checkin->id);
                        }
                    } else {
                        // Waiting for peers to sync from home (offline delay!)
                        $checkin->status = Checkin::STATUS_PROVISIONAL;
                        $checkin->confidence_score = max($checkin->confidence_score, 0.55);
                        $checkin->save();
                    }
                } elseif ($checkin->primary_method === 'gps_only') {
                    $this->decideGpsOnlyCheckin($checkin, $campaign, $inMain, $edges);
                }
            }

            // 5. Re-evaluate witness-assisted / supervisor check-ins for this day
            $assisted = Checkin::query()
                ->where('campaign_id', $campaign->id)
                ->where('checked_in_mosque_id', $mosque->id)
                ->whereDate('fajr_date', $fajrDate)
                ->whereIn('primary_method', ['supervisor_direct', 'peer_assist'])
                ->whereNotIn('status', [Checkin::STATUS_REJECTED, Checkin::STATUS_DISPUTED])
                ->with(['witnesses.witness', 'student'])
                ->get();

            foreach ($assisted as $checkin) {
                $this->evaluateWitnessCheckin($checkin, $campaign, $mosque, $fajrDate, $mainSet);
            }

            return $run;
        });
    }

    /**
     * Evaluate a witness-assisted or supervisor-recorded check-in (elementary kids / phoneless students).
     * Enforces:
     * - High-trust/Absolute supervisor (>=0.85) -> Immediate approval + Transparency Broadcast to all supervisors.
     * - Low-trust supervisor (<0.85) -> Requires cumulative weight >= 1.00 from supervisors VERIFIED PRESENT today.
     * - Peer check-in -> Requires cumulative weight (+ 0.60 live face match OR independent co-witnesses) >= 1.00.
     *
     * @param  array<int, int>  $mainSet
     */
    /**
     * A phone alone in the mosque (no Bluetooth peer, no QR). It already passed the hard
     * gates at sync: inside the geofence, no mock location, no clock tampering, inside the
     * window, live face. GPS alone is weaker evidence than a peer, so:
     *  - absolutely trusted users are approved (they are trusted by definition);
     *  - inside a supervisor's test window it is approved (records are flagged and purgeable);
     *  - if a peer's Bluetooth did see this phone after all, it counts like a mesh check-in;
     *  - everyone else waits for a supervisor (co-sign) or the admin — never auto-rejected.
     * GPS-only approvals never grow trust.
     */
    private function decideGpsOnlyCheckin(Checkin $checkin, Campaign $campaign, bool $inMain, int $edges): void
    {
        if ($checkin->status === Checkin::STATUS_APPROVED) {
            $checkin->save();

            return;
        }

        $student = $checkin->student;
        $absolute = $student !== null && $student->is_absolute_trusted && $student->effectiveTrustScore() >= 1.0;

        if ($absolute || $checkin->is_test || ($inMain && $edges >= 1)) {
            $checkin->confidence_score = $edges >= 1
                ? min(1.0, round(0.75 + min(0.25, $edges * 0.08), 4))
                : ($absolute ? 0.80 : 0.60);
            $this->approveCheckinAndUpdateRewards($checkin, $campaign, false);

            return;
        }

        if ($checkin->status !== Checkin::STATUS_PENDING_REVIEW) {
            $checkin->status = Checkin::STATUS_PENDING_REVIEW;
            $checkin->confidence_score = max((float) $checkin->confidence_score, 0.40);
        }
        $checkin->save();
    }

    public function evaluateWitnessCheckin(
        Checkin $checkin,
        Campaign $campaign,
        Mosque $mosque,
        string $fajrDate,
        array $mainSet = [],
    ): Checkin {
        $witnesses = $checkin->witnesses()->with('witness')->get();
        $totalWeight = 0.0;
        $hasHighTrustDirect = false;
        $primaryHighTrustActor = null;
        $hasFaceMatch = false;
        $hasPin = false;

        foreach ($witnesses as $w) {
            $actor = $w->witness;
            if (! $actor) {
                continue;
            }

            $isPresentToday = isset($mainSet[$actor->id])
                || $actor->is_absolute_trusted
                || Checkin::query()
                    ->where('student_id', $actor->id)
                    ->where('checked_in_mosque_id', $mosque->id)
                    ->whereDate('fajr_date', $fajrDate)
                    ->whereIn('status', [Checkin::STATUS_APPROVED, Checkin::STATUS_PROVISIONAL])
                    ->exists();

            if ($w->witness_verified_present_today !== $isPresentToday) {
                $w->witness_verified_present_today = $isPresentToday;
                $w->save();
            }

            // Hard Gate: Witness MUST be verified present at the mosque today!
            if (! $isPresentToday) {
                continue;
            }

            $effTrust = $actor->effectiveTrustScore();
            $w->witness_trust_snapshot = $effTrust;
            $w->witness_is_absolute = $actor->is_absolute_trusted;
            $w->save();

            // Repeat-pair anti-collusion penalty (>3 consecutive days without face match)
            $penalty = 0.0;
            if (! $w->has_live_face_match && ! $actor->is_absolute_trusted && $effTrust < self::HIGH_TRUST_SUPERVISOR_THRESHOLD) {
                $recentSamePair = CheckinWitness::query()
                    ->where('witness_user_id', $actor->id)
                    ->where('has_live_face_match', false)
                    ->whereHas('checkin', function ($q) use ($checkin, $fajrDate) {
                        $q->where('student_id', $checkin->student_id)
                            ->whereDate('fajr_date', '<', $fajrDate)
                            ->whereDate('fajr_date', '>=', CarbonImmutable::parse($fajrDate)->subDays(4)->toDateString());
                    })
                    ->count();
                if ($recentSamePair >= 3) {
                    $penalty = self::REPEAT_PAIR_PENALTY;
                }
            }

            $totalWeight += max(0.0, $effTrust - $penalty);

            if ($actor->isHighTrustSupervisor()) {
                $hasHighTrustDirect = true;
                $primaryHighTrustActor = $actor;
            }

            if ($w->has_live_face_match) {
                $hasFaceMatch = true;
            }
            if ($w->pin_verified) {
                $hasPin = true;
            }
        }

        if ($hasFaceMatch) {
            $totalWeight += self::FACE_MATCH_BONUS_WEIGHT;
        }
        if ($hasPin) {
            $totalWeight += self::PIN_BONUS_WEIGHT;
        }

        $checkin->cumulative_witness_weight = round($totalWeight, 4);
        $checkin->confidence_score = min(1.0, round($totalWeight, 4));

        $wasAlreadyApproved = $checkin->status === Checkin::STATUS_APPROVED;

        if ($hasHighTrustDirect || $totalWeight >= self::WITNESS_QUORUM_THRESHOLD) {
            $this->approveCheckinAndUpdateRewards($checkin, $campaign, false);

            // Emit Mandatory Supervisor Transparency Broadcast (prevent secret forgery!)
            if (! $wasAlreadyApproved) {
                $actorForEvent = $primaryHighTrustActor ?? $witnesses->first()?->witness;
                if ($actorForEvent) {
                    $this->emitTransparencyBroadcast(
                        mosque: $mosque,
                        fajrDate: $fajrDate,
                        checkin: $checkin,
                        actor: $actorForEvent,
                        actionType: $hasHighTrustDirect ? 'direct_high_trust_checkin' : 'quorum_cosign_completed',
                        summaryAr: $hasHighTrustDirect
                            ? "قام المشرف ({$actorForEvent->name}) بتسجيل حضور ({$checkin->student?->name}) بتسجيل إشرافي مباشر — شفافية كاملة لباقي المشرفين."
                            : "اكتمل نصاب ثقة الشهود الحاضرين (".round($totalWeight * 100)."%) لاعتماد حضور ({$checkin->student?->name})."
                    );
                }
            }
        } elseif ($checkin->primary_method === 'supervisor_direct') {
            $checkin->status = Checkin::STATUS_AWAITING_QUORUM;
            $checkin->save();

            $firstActor = $witnesses->first()?->witness;
            if ($firstActor && ! SupervisorTransparencyEvent::where('checkin_id', $checkin->id)->where('action_type', 'quorum_cosign_started')->exists()) {
                $remaining = max(0.0, round(self::WITNESS_QUORUM_THRESHOLD - $totalWeight, 2));
                $this->emitTransparencyBroadcast(
                    mosque: $mosque,
                    fajrDate: $fajrDate,
                    checkin: $checkin,
                    actor: $firstActor,
                    actionType: 'quorum_cosign_started',
                    summaryAr: "بادر ({$firstActor->name}) بتسجيل حضور ({$checkin->student?->name}) بثقة جزئية (".round($totalWeight * 100)."%) — بانتظار تأييد مشرفين حاضرين اليوم لإكمال النصاب (متبقٍ ".round($remaining * 100)."%)."
                );
            }
        } elseif ($totalWeight >= 0.70) {
            $checkin->status = Checkin::STATUS_PROVISIONAL;
            $checkin->save();
        } else {
            $checkin->status = Checkin::STATUS_PENDING_REVIEW;
            $checkin->save();
        }

        return $checkin->fresh();
    }

    /**
     * Approve a check-in idempotently, award points, update StreakState, and grow diversity-gated EigenTrust.
     */
    public function approveCheckinAndUpdateRewards(Checkin $checkin, Campaign $campaign, bool $growTrust): void
    {
        if ($checkin->status === Checkin::STATUS_APPROVED) {
            return;
        }

        $checkin->status = Checkin::STATUS_APPROVED;
        $checkin->save();

        // Configurable rules engine: rebuilds this student's points + streak from facts
        // (base, early bonus, streak bonuses, escalating rewards, daily cap, manual adjustments).
        if ($checkin->student) {
            $this->points->recalculateStudent($checkin->student, $campaign);
            $checkin->refresh();
        }
        $fajrCarbon = CarbonImmutable::parse($checkin->fajr_date);

        // Gradual Diversity-Gated EigenTrust Growth (0.10 -> 0.95)
        if ($growTrust && $checkin->student && ! $checkin->student->is_absolute_trusted) {
            $student = $checkin->student;
            $since = $fajrCarbon->subDays(14)->toDateString();
            $uniquePeers = BleSighting::query()
                ->where('observer_user_id', $student->id)
                ->where('is_bidirectional', true)
                ->whereDate('fajr_date', '>=', $since)
                ->distinct('resolved_observed_user_id')
                ->count('resolved_observed_user_id');

            // DiversityFactor scales smoothly: 1-2 same buddies => ~0.15-0.30, 8+ diverse peers => 1.0
            $diversity = min(1.0, round($uniquePeers / 8.0, 4));
            $student->diversity_index = $diversity;

            if (! ($student->slashed_until && $student->slashed_until->isFuture())) {
                $delta = 0.04 * max(0.15, $diversity);
                $student->trust_score = min(0.95, round((float) $student->trust_score + $delta, 4));
            }
            $student->save();
        }
    }

    /**
     * Asymmetric Trust Slashing: fast penalty on confirmed fraud / Sybil / face-swap abuse.
     */
    public function slashUserTrust(User $user, string $reason, ?int $mosqueId = null, ?int $checkinId = null): void
    {
        if ($user->is_absolute_trusted) {
            // Silent Super Admin alert even for absolute-trusted accounts (safety valve against compromised device)
            $this->audit->record(
                action: 'absolute_trusted_anomaly_alert',
                payload: ['user_id' => $user->id, 'reason' => $reason, 'checkin_id' => $checkinId],
                actorId: $user->id,
                mosqueId: $mosqueId,
                subjectType: 'user',
                subjectId: $user->id,
            );

            return;
        }

        $oldTrust = (float) $user->trust_score;
        $user->trust_score = 0.0;
        $user->fraud_strikes = (int) $user->fraud_strikes + 1;
        $user->slashed_until = now()->utc()->addDays(14);
        $user->save();

        $this->audit->record(
            action: 'trust_slashed',
            payload: [
                'user_id' => $user->id,
                'old_trust' => $oldTrust,
                'new_trust' => 0.0,
                'reason' => $reason,
                'checkin_id' => $checkinId,
                'slashed_until' => $user->slashed_until->toIso8601String(),
            ],
            actorId: $user->id,
            mosqueId: $mosqueId,
            subjectType: 'user',
            subjectId: $user->id,
        );
    }

    /**
     * Create a live transparency event broadcast to all coordinators/supervisors in the mosque.
     */
    public function emitTransparencyBroadcast(
        Mosque $mosque,
        string $fajrDate,
        Checkin $checkin,
        User $actor,
        string $actionType,
        string $summaryAr,
    ): SupervisorTransparencyEvent {
        $otherSupervisorsCount = User::query()
            ->where('mosque_id', $mosque->id)
            ->whereIn('role', [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN])
            ->where('id', '!=', $actor->id)
            ->where('status', 'active')
            ->count();

        $event = SupervisorTransparencyEvent::create([
            'mosque_id' => $mosque->id,
            'fajr_date' => $fajrDate,
            'checkin_id' => $checkin->id,
            'actor_user_id' => $actor->id,
            'student_id' => $checkin->student_id,
            'action_type' => $actionType,
            'actor_trust_snapshot' => $actor->effectiveTrustScore(),
            'summary_ar' => $summaryAr,
            'notified_supervisors_count' => $otherSupervisorsCount,
        ]);

        $this->audit->record(
            action: $actionType,
            payload: [
                'transparency_event_id' => $event->id,
                'checkin_id' => $checkin->id,
                'student_id' => $checkin->student_id,
                'actor_trust' => $actor->effectiveTrustScore(),
                'notified_supervisors' => $otherSupervisorsCount,
                'summary_ar' => $summaryAr,
            ],
            actorId: $actor->id,
            mosqueId: $mosque->id,
            subjectType: 'checkin',
            subjectId: $checkin->id,
        );

        $this->push->notifyMosqueSupervisors(
            mosque: $mosque,
            excludeUserId: $actor->id,
            titleAr: 'إشعار شفافية — رجال الفجر',
            bodyAr: $summaryAr,
            data: [
                'event_id' => (string) $event->id,
                'checkin_id' => (string) $checkin->id,
                'action_type' => $actionType,
            ],
        );

        return $event;
    }
}
