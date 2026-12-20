<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\BleSighting;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\User;
use App\Models\UserDevice;
use App\Services\AttendancePolicy;
use App\Services\CryptoEnvelopeService;
use App\Services\FaceGuardService;
use App\Services\MeshPackService;
use App\Services\PostQuantumAuditService;
use App\Services\PrayerTimeService;
use App\Services\ZeroTrustConsensusService;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Laravel\Sanctum\PersonalAccessToken;

class OfflineSyncController extends Controller
{
    public function __construct(
        private readonly PrayerTimeService $prayerTimes,
        private readonly CryptoEnvelopeService $crypto,
        private readonly ZeroTrustConsensusService $consensus,
        private readonly PostQuantumAuditService $audit,
        private readonly FaceGuardService $faceGuard,
        private readonly MeshPackService $meshPack,
    ) {}

    /**
     * Daily lightweight (~30 KB) offline bootstrap pack downloaded once on home Wi-Fi:
     * - Tamper-proof server UTC anchor
     * - 30-day Fajr schedule with campaign-specific closing times
     * - Lightweight mosque student roster (NO phone numbers/sensitive PII, NO printed cards needed!)
     * - User's active BLE rotating seed + current trust score
     */
    /** @return array{fajr_date: string, status: string, rejection_reason: ?string}|null */
    private function todayCheckin(User $user, Mosque $mosque, Campaign $campaign): ?array
    {
        $fajrDate = $this->prayerTimes->evaluateTimestamp(
            $mosque,
            CarbonImmutable::now(),
            (int) $campaign->checkin_window_minutes
        )['fajr_date'];
        $checkin = Checkin::query()
            ->where('student_id', $user->id)
            ->where('campaign_id', $campaign->id)
            ->where('fajr_date', $fajrDate)
            ->where('prayer', 'fajr')->where('is_test', $mosque->isTestModeActive())
            ->first(['fajr_date', 'is_test', 'status', 'rejection_reason']);

        return $checkin ? [
            'fajr_date' => $fajrDate, 'campaign_id' => $campaign->id, 'is_test' => (bool) $checkin->is_test,
            'status' => $checkin->status,
            'rejection_reason' => $checkin->rejection_reason,
        ] : null;
    }

    public function bootstrapOfflinePack(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        $mosque = $user->mosque;
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();

        if (! $mosque || $mosque->status !== 'active' || ! $campaign) {
            return response()->json(['message' => 'لا يوجد مسجد أو حملة نشطة مرتبطة بهذا الحساب.'], 404);
        }

        $todayLocal = CarbonImmutable::now($mosque->timezone ?: 'Asia/Amman')->toDateString();
        $locationKey = hash('sha256', implode('|', [$mosque->latitude, $mosque->longitude, $mosque->timezone, $mosque->calc_method]));
        $scheduleCacheKey = "fajr:sched30:{$mosque->id}:{$todayLocal}:{$locationKey}:{$mosque->adhan_offset_min}:{$mosque->iqamah_offset_min}:{$campaign->checkin_window_minutes}:t".($mosque->isTestModeActive() ? $mosque->test_mode_until->getTimestamp() : 0).'-'.($mosque->test_mode_started_at?->getTimestamp() ?? 0);
        $schedule = Cache::remember(
            $scheduleCacheKey,
            now()->addHours(6),
            fn () => $this->prayerTimes->getScheduleForDays(
                $mosque,
                30,
                (int) $campaign->checkin_window_minutes
            )
        );

        $schedule = array_values(array_filter($schedule, fn ($w) => $campaign->covers($w['fajr_date']) && in_array('fajr', $campaign->prayers(), true)));
        foreach ($schedule as &$window) {
            $window['attendance_ticket'] = AttendancePolicy::issue($campaign, $mosque, $window);
            $window['campaign_id'] = $campaign->id;
        }
        unset($window);
        $canSeeCodes = in_array($user->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true);
        $roster = User::query()
            ->where('mosque_id', $mosque->id)
            ->where('status', 'active')
            ->where('role', User::ROLE_STUDENT)->withExists('biometric')
            ->orderBy('name')
            ->get(['id', 'name', 'short_code', 'age_group', 'has_phone', 'role'])
            ->map(fn (User $u) => [
                'id' => $u->id,
                'name' => $u->name,
                // A member's code is also a sign-in identifier: only supervisors see it.
                'short_code' => $canSeeCodes ? $u->short_code : null,
                'age_group' => $canSeeCodes ? $u->age_group : '',
                'has_phone' => $u->has_phone,
                'has_biometric' => (bool) $u->biometric_exists,
            ]);

        // The part of this pack any member may relay to a phone that has been offline:
        // sealed and signed by the server, with no member codes in it.
        $mosqueData = [
            'id' => $mosque->id,
            'name' => $mosque->name,
            'latitude' => (float) $mosque->latitude,
            'longitude' => (float) $mosque->longitude,
            'geofence_radius_m' => (int) $mosque->geofence_radius_m,
            'timezone' => $mosque->timezone,
            'utc_offset_minutes' => CarbonImmutable::now($mosque->timezone ?: 'Asia/Amman')->offsetMinutes,
        ];
        $meshContent = [
            'mosque' => $mosqueData,
            'test_mode' => [
                'active' => $mosque->isTestModeActive(),
                'until_utc_ms' => $mosque->isTestModeActive() ? $mosque->test_mode_until->getTimestampMs() : null,
            ],
            'fajr_schedule_30d' => $schedule,
            'mosque_roster' => [],
        ];

        $device = $this->sessionDevice($user);
        $bleSeedHex = $device ? $this->crypto->decryptSeed($device->ble_ephemeral_seed_encrypted) : null;
        $streak = StreakState::where('student_id', $user->id)->where('campaign_id', $campaign->id)->first();

        return response()->json([
            'server_utc_ms' => now()->utc()->getTimestampMs(),
            'ble_slot_seconds' => CryptoEnvelopeService::BLE_SLOT_SECONDS,
            'ble_magic_hex' => CryptoEnvelopeService::BLE_MAGIC_HEX,
            'ble_ephemeral_seed' => $bleSeedHex,
            // Day-keyed, transformed face templates so a friend's face can be checked offline.
            'face_guard' => $this->faceGuard->packFor($mosque, $user->id),
            'test_mode' => [
                'active' => $mosque->isTestModeActive(),
                'until_utc_ms' => $mosque->isTestModeActive() ? $mosque->test_mode_until->getTimestampMs() : null,
            ],
            'campaign' => [
                'id' => $campaign->id,
                'prayers' => $campaign->prayers(),
                'name' => $campaign->name,
                'checkin_window_minutes' => $campaign->checkin_window_minutes,
                'points_base' => $campaign->points_base,
                'points_early' => $campaign->points_early,
            ],
            'mosque' => $mosqueData,
            'user_trust' => [
                'trust_score' => $user->effectiveTrustScore(),
                'is_absolute_trusted' => $user->hasAbsoluteTrust(),
                'diversity_index' => (float) $user->diversity_index,
                'streak' => $streak ? [
                    'current_streak' => $streak->current_streak,
                    'longest_streak' => $streak->longest_streak,
                    'total_points' => $streak->total_points,
                ] : ['current_streak' => 0, 'longest_streak' => 0, 'total_points' => 0],
            ],
            'fajr_schedule_30d' => $schedule,
            'mosque_roster' => $roster,
            // The server's record of this user's check-in for the current Fajr date (or null).
            // The app reconciles with it, so a record removed by an admin (e.g. purged test
            // check-ins) no longer shows as "checked in" on the phone.
            'today_checkin' => $this->todayCheckin($user, $mosque, $campaign),
            'mesh' => [
                'key' => base64_encode($this->meshPack->keyFor($mosque)),
                'server_public_key' => base64_encode($this->meshPack->publicKey()),
                'sealed' => $this->meshPack->seal($mosque, $meshContent),
            ],
        ]);
    }

    /**
     * Unified Idempotent Offline Outbox Sync Endpoint (triggered instantly upon connectivity).
     * Processes:
     * 1. Recorder's own check-in (with dual GNSS+Monotonic time & Door GPS Pre-Lock check)
     * 2. All mutual BLE/QR sightings observed inside the mosque
     * 3. Peer/Supervisor check-ins for phoneless elementary kids (with Anti-Face-Swap & Quorum)
     * 4. Recomputes Mosque Zero-Trust Quorum & Transparency broadcasts!
     */
    public function syncOutbox(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();
        $validated = $request->validate([
            'campaign_id' => ['nullable', 'integer', 'min:1'],
            'attendance_ticket' => ['nullable', 'string', 'max:4096'],
            'device_uid' => ['nullable', 'string', 'max:128'],
            'sig_alg' => ['nullable', 'in:ed25519,ed25519+ml-dsa-44'],
            'signed_payload' => ['nullable', 'string', 'max:524288'],
            'payload_signature_ed25519' => ['nullable', 'string', 'max:128'],
            'payload_signature_mldsa44' => ['nullable', 'string'],
            'mosque_id' => ['nullable', 'integer', 'exists:mosques,id'],

            'self_checkin' => ['nullable', 'array'],
            'self_checkin.idempotency_key' => ['nullable', 'string', 'max:100'],
            // gps_only: one phone alone in the mosque. Same hard GPS gates; see ZeroTrustConsensusService.
            'self_checkin.primary_method' => ['nullable', 'in:ble_mesh,peer_qr,gps_only'],
            // A Bluetooth or QR check-in may arrive without a location fix (indoors before dawn
            // a satellite fix often fails): the phone then sends null, never 0,0 or a stale fix.
            'self_checkin.gps_lat' => ['nullable', 'numeric', 'between:-90,90', 'required_with:self_checkin.gps_lng'],
            'self_checkin.gps_lng' => ['nullable', 'numeric', 'between:-180,180', 'required_with:self_checkin.gps_lat'],
            'self_checkin.gps_accuracy_m' => ['nullable', 'numeric', 'gt:0', 'max:10000'],
            'self_checkin.captured_at_utc_ms' => ['nullable', 'integer', 'min:1', 'max:4102444800000'],
            'self_checkin.gps_utc_ms' => ['required_with:self_checkin', 'integer', 'between:1,4102444800000'],
            'self_checkin.monotonic_utc_ms' => ['required_with:self_checkin', 'integer', 'between:1,4102444800000'],
            'self_checkin.is_mock_location' => ['nullable', 'boolean'],
            'self_checkin.self_face_liveness_score' => ['nullable', 'numeric', 'between:0,1'],
            'self_checkin.bssid_hashes' => ['nullable', 'array', 'max:32'],
            'self_checkin.bssid_hashes.*' => ['string', 'max:128'],

            'ble_sightings' => ['nullable', 'array', 'max:200'],
            'ble_sightings.*.observed_ephemeral_token' => ['required', 'string', 'max:64'],
            'ble_sightings.*.rssi' => ['required', 'integer', 'between:-120,0'],
            'ble_sightings.*.time_slot' => ['required', 'integer'],
            'ble_sightings.*.observed_at_utc_ms' => ['required', 'integer'],

            'assisted_checkins' => ['nullable', 'array', 'max:50'],
            'assisted_checkins.*.student_id' => ['required', 'integer', 'exists:users,id'],
            'assisted_checkins.*.captured_at_utc_ms' => ['required', 'integer'],
            'assisted_checkins.*.face_probe_vector' => ['nullable', 'array', 'min:64', 'max:512'],
            'assisted_checkins.*.face_probe_vector.*' => ['numeric', 'between:-10000,10000'],
            'assisted_checkins.*.face_liveness_score' => ['nullable', 'numeric', 'between:0,1'],
            'assisted_checkins.*.gps_lat' => ['nullable', 'numeric', 'between:-90,90'],
            'assisted_checkins.*.gps_lng' => ['nullable', 'numeric', 'between:-180,180'],
            'assisted_checkins.*.gps_accuracy_m' => ['nullable', 'numeric', 'gt:0', 'max:10000'],
            'assisted_checkins.*.gps_utc_ms' => ['nullable', 'integer'],
            'assisted_checkins.*.is_mock_location' => ['nullable', 'boolean'],
            'assisted_checkins.*.as_supervisor' => ['nullable', 'boolean'],
        ]);

        $mosque = $actor->mosque;
        if (! $mosque || $mosque->status !== 'active' || (int) ($validated['mosque_id'] ?? $mosque->id) !== $mosque->id) {
            return response()->json(['message' => 'هذا المسجد غير متاح لحسابك.'], 403);
        }

        // Accept older signed clients using the header, plus the body field for
        // large BLE sweeps that exceed a proxy's single-header limit.
        $device = $this->sessionDevice($actor, $validated['device_uid'] ?? null);
        $canonical = $validated['signed_payload'] ?? $request->header('X-Signed-Payload', '');
        $signature = $validated['payload_signature_ed25519'] ?? '';
        if (! $device || $canonical === '' || $signature === '') {
            return response()->json(['message' => 'يلزم توقيع من جهاز الحساب.', 'code' => 'DEVICE_SIGNATURE_REQUIRED'], 401);
        }
        if (! $this->signedPayloadMatchesBody($canonical, $request)) {
            return response()->json(['message' => 'فشل التحقق من التوقيع الرقمي للجهاز.', 'code' => 'SIGNED_PAYLOAD_MISMATCH'], 401);
        }
        if (! $this->crypto->verifyDeviceSignature($device, $canonical, $signature, $validated['payload_signature_mldsa44'] ?? null)) {
            return response()->json(['message' => 'فشل التحقق من التوقيع الرقمي للجهاز.'], 401);
        }

        return DB::transaction(function () use ($validated, $actor, $device, $mosque, $canonical, $request) {
            $mosque = Mosque::whereKey($mosque->id)->lockForUpdate()->firstOrFail();
            $actor = User::whereKey($actor->id)->lockForUpdate()->firstOrFail();
            abort_unless($actor->status === 'active' && $mosque->status === 'active' && $actor->mosque_id === $mosque->id, 403);
            $device = UserDevice::whereKey($device->id)->where('is_active', true)->where('user_id', $actor->id)->lockForUpdate()->firstOrFail();
            $operation = hash('sha256', 'attendance:'.$actor->id.':'.$device->id.':'.$canonical);
            $receipt = DB::table('operation_receipts')->where('operation', $operation)->first();
            if ($receipt) {
                $saved = json_decode($receipt->result, true, flags: JSON_THROW_ON_ERROR);
                if ($saved['self_checkin'] && ($row = Checkin::find($saved['self_checkin']['checkin_id']))) {
                    $saved['self_checkin'] = array_replace($saved['self_checkin'], $row->only(['status', 'rejection_reason', 'confidence_score', 'points_awarded', 'peer_edge_count']));
                }
                foreach ($saved['assisted_checkins'] as &$item) {
                    if (isset($item['checkin_id']) && ($row = Checkin::find($item['checkin_id']))) {
                        $item = array_replace($item, $row->only(['status', 'points_awarded']));
                    }
                }

                return response()->json($saved);
            }
            $grant = AttendancePolicy::resolve($validated['attendance_ticket'] ?? null, $mosque);
            if ($grant) {
                abort_unless((int) ($validated['campaign_id'] ?? 0) === $grant['campaign'], 422, 'الحملة غير مطابقة لجدول الصلاة.');
                $campaign = Campaign::findOrFail($grant['campaign']);
            } else {
                abort_if(isset($validated['campaign_id']), 422, 'يلزم جدول الصلاة الموثّق.');
                $campaign = Campaign::where('status', 'active')->latest('id')->firstOrFail();
            }
            $device->update(['last_synced_at' => now()->utc(), 'app_check_tier' => $request->attributes->get('app_check_tier', 'unknown')]);

            $touchedDates = [];
            $selfResult = null;
            $assistedResults = [];

            // 1. Process Self Check-in (Hard Gates: Mock GPS, Geofence, Dual Clock Drift, 30-Min Fajr Window)
            if (! empty($validated['self_checkin'])) {
                $sc = $validated['self_checkin'];
                $gpsUtc = CarbonImmutable::createFromTimestampMsUTC((int) $sc['gps_utc_ms']);
                $monoUtc = CarbonImmutable::createFromTimestampMsUTC((int) $sc['monotonic_utc_ms']);
                $clockDriftSec = abs($gpsUtc->getTimestamp() - $monoUtc->getTimestamp());

                $capture = isset($sc['captured_at_utc_ms']) ? CarbonImmutable::createFromTimestampMsUTC((int) $sc['captured_at_utc_ms']) : $gpsUtc;
                $method = $sc['primary_method'] ?? 'ble_mesh';
                $hasFix = isset($sc['gps_lat'], $sc['gps_lng']);
                // Only records sealed by the previous app predate both measurement fields.
                $legacyFix = ! $grant && ! array_key_exists('captured_at_utc_ms', $sc) && ! array_key_exists('gps_accuracy_m', $sc);
                $precise = $hasFix && ($legacyFix || (isset($sc['gps_accuracy_m'], $sc['is_mock_location'])
                    && $sc['gps_accuracy_m'] > 0 && $sc['gps_accuracy_m'] <= AttendancePolicy::maxGpsAccuracy((int) ($grant['radius'] ?? $mosque->geofence_radius_m))));
                $distanceM = $hasFix ? $this->prayerTimes->distanceMeters(
                    (float) ($grant['lat'] ?? $mosque->latitude),
                    (float) ($grant['lng'] ?? $mosque->longitude),
                    (float) $sc['gps_lat'],
                    (float) $sc['gps_lng']
                ) : null;

                $windowEval = AttendancePolicy::evaluate($grant, $mosque, $campaign, $capture);

                $fajrDate = $windowEval['fajr_date'];
                $touchedDates[$fajrDate][(int) $windowEval['is_test']] = true;

                $rejectionReason = null;
                if ($this->captureTimeIsImpossible($capture, $grant) || $this->captureTimeIsImpossible($gpsUtc, $grant) || $this->captureTimeIsImpossible($monoUtc, $grant)) {
                    // A capture "from the future" (or from long ago) is forged: a phone cannot have
                    // recorded tomorrow's Fajr today, whatever its own clock says.
                    $rejectionReason = 'capture_time_invalid';
                } elseif (! empty($sc['is_mock_location'])) {
                    $rejectionReason = 'mock_location_detected';
                } elseif ($clockDriftSec > 120 || abs($capture->getTimestamp() - $monoUtc->getTimestamp()) > 120 || abs($capture->getTimestamp() - $gpsUtc->getTimestamp()) > 120) {
                    $rejectionReason = 'offline_clock_tampering';
                } elseif (! $windowEval['in_window']) {
                    $rejectionReason = 'outside_fajr_window';
                } elseif (! $hasFix && $method === 'gps_only') {
                    // Location is the only evidence of a GPS-only check-in: without a fix there is none.
                    $rejectionReason = 'gps_fix_missing';
                } elseif ($hasFix && ($distanceM > (int) ($grant['radius'] ?? $mosque->geofence_radius_m) + min(30, (float) ($sc['gps_accuracy_m'] ?? 0)) || ((float) $sc['gps_lat'] === 0.0 && (float) $sc['gps_lng'] === 0.0))) {
                    // A Bluetooth/QR check-in without a fix skips this gate: its proximity evidence
                    // is the mutual sighting graph, which the mosque quorum decides on.
                    $rejectionReason = 'outside_mosque_geofence';
                } elseif ($method === 'gps_only' && ! $precise) {
                    $rejectionReason = 'location_accuracy_insufficient';
                } elseif ((float) ($sc['self_face_liveness_score'] ?? 0) < 0.65) {
                    $rejectionReason = 'failed_face_liveness';
                }

                // Optional passive Android Wi-Fi BSSID overlap score
                $bssidOverlap = 0.0;
                if (! empty($sc['bssid_hashes']) && is_array($mosque->bssid_hashes_json) && count($mosque->bssid_hashes_json) > 0) {
                    $matches = count(array_intersect($sc['bssid_hashes'], $mosque->bssid_hashes_json));
                    $bssidOverlap = min(1.0, round($matches / max(1, min(3, count($mosque->bssid_hashes_json))), 4));
                }

                $checkin = Checkin::firstOrNew([
                    'campaign_id' => $campaign->id,
                    'student_id' => $actor->id,
                    'fajr_date' => $fajrDate,
                    'prayer' => $windowEval['prayer'],
                    'is_test' => (bool) $windowEval['is_test'],
                ]);

                if ($checkin->status !== Checkin::STATUS_APPROVED && $checkin->status !== Checkin::STATUS_DISPUTED && ! in_array($checkin->rejection_reason, ['admin_rejected', 'dispute_confirmed_absent'], true)) {
                    $checkin->location_verified = $precise && $rejectionReason === null;
                    $checkin->mosque_id = $actor->mosque_id ?? $mosque->id;
                    $checkin->checked_in_mosque_id = $mosque->id;
                    $checkin->primary_method = $checkin->location_verified && $grant ? 'gps_only' : $method;
                    $checkin->is_early = $windowEval['is_early'];
                    $checkin->is_test = (bool) $windowEval['is_test'];
                    $checkin->gps_lat = $hasFix ? (float) $sc['gps_lat'] : null;
                    $checkin->gps_lng = $hasFix ? (float) $sc['gps_lng'] : null;
                    $checkin->gps_distance_m = $distanceM;
                    $checkin->gps_utc = $gpsUtc;
                    $checkin->monotonic_utc = $monoUtc;
                    $checkin->bssid_overlap_score = $bssidOverlap;
                    $checkin->self_face_liveness_score = isset($sc['self_face_liveness_score']) ? (float) $sc['self_face_liveness_score'] : null;
                    $checkin->idempotency_key = hash('sha256', implode(':', [$actor->id, $campaign->id, $fajrDate, $windowEval['prayer'], (int) $windowEval['is_test']]));
                    $checkin->synced_at = now()->utc();

                    if ($rejectionReason !== null) {
                        $checkin->status = Checkin::STATUS_REJECTED;
                        $checkin->rejection_reason = $rejectionReason;
                        $checkin->confidence_score = 0.0;
                        $checkin->save();

                        if (! $windowEval['is_test'] && in_array($rejectionReason, ['mock_location_detected', 'offline_clock_tampering'], true)) {
                            $this->consensus->slashUserTrust($actor, $rejectionReason, $mosque->id, $checkin->id);
                        }
                    } else {
                        $checkin->status = Checkin::STATUS_PROVISIONAL;
                        $checkin->rejection_reason = null;
                        $checkin->save();
                    }
                }

                // Mesh/QR check-ins that also carry a verified location are approved by the
                // quorum pass below (with trust growth when peers corroborate them).
                if ($checkin->location_verified && $checkin->status === Checkin::STATUS_PROVISIONAL && $method === 'gps_only') {
                    $checkin->confidence_score = 0.90;
                    $this->consensus->approveCheckinAndUpdateRewards($checkin, $campaign, false);
                }
                $selfResult = [
                    'checkin_id' => $checkin->id,
                    'campaign_id' => $campaign->id, 'is_test' => (bool) $checkin->is_test,
                    'fajr_date' => $fajrDate,
                    'status' => $checkin->status,
                    'rejection_reason' => $checkin->rejection_reason,
                    'gps_distance_m' => $distanceM,
                    'is_early' => $checkin->is_early,
                ];
            }

            // 2. Store Mutual BLE Sightings
            foreach ($validated['ble_sightings'] ?? [] as $s) {
                $obsUtc = CarbonImmutable::createFromTimestampMsUTC((int) $s['observed_at_utc_ms']);
                $eval = AttendancePolicy::evaluate($grant, $mosque, $campaign, $obsUtc);
                $slot = intdiv($obsUtc->getTimestamp(), CryptoEnvelopeService::BLE_SLOT_SECONDS);
                if (! $eval['in_window'] || $this->captureTimeIsImpossible($obsUtc, $grant) || abs($slot - (int) $s['time_slot']) > 2) {
                    continue;
                }
                $touchedDates[$eval['fajr_date']][(int) $eval['is_test']] = true;

                BleSighting::firstOrCreate(
                    [
                        'mosque_id' => $mosque->id,
                        'fajr_date' => $eval['fajr_date'],
                        'campaign_id' => $campaign->id, 'is_test' => (bool) $eval['is_test'], 'observer_user_id' => $actor->id,
                        'observed_ephemeral_token' => $s['observed_ephemeral_token'],
                        'time_slot' => (int) $s['time_slot'],
                    ],
                    [
                        'observer_device_id' => $device?->id,
                        'rssi' => (int) $s['rssi'],
                        'observed_at_utc' => $obsUtc,
                    ]
                );
            }

            // 3. Process Assisted Check-ins (Elementary Kids / Phoneless Students / Supervisor Direct)
            foreach ($validated['assisted_checkins'] ?? [] as $item) {
                $targetStudent = User::with('biometric')->lockForUpdate()->findOrFail((int) $item['student_id']);
                if ($targetStudent->id === $actor->id) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'invalid_assist_target'];

                    continue;
                }
                // Only active students of this mosque (or the helper's own mosque) can be vouched for.
                if ($targetStudent->role !== User::ROLE_STUDENT
                    || $targetStudent->status !== 'active'
                    || ! in_array($targetStudent->mosque_id, array_filter([$mosque->id, $actor->mosque_id]), true)) {
                    $assistedResults[] = [
                        'student_id' => $targetStudent->id,
                        'status' => 'rejected',
                        'reason' => 'student_not_in_mosque',
                    ];

                    continue;
                }

                $capUtc = CarbonImmutable::createFromTimestampMsUTC((int) $item['captured_at_utc_ms']);
                if ($this->captureTimeIsImpossible($capUtc, $grant)) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'capture_time_invalid'];

                    continue;
                }
                $eval = AttendancePolicy::evaluate($grant, $mosque, $campaign, $capUtc);
                $fajrDate = $eval['fajr_date'];
                $touchedDates[$fajrDate][(int) $eval['is_test']] = true;

                if (! $eval['in_window']) {
                    $assistedResults[] = [
                        'student_id' => $targetStudent->id,
                        'status' => 'rejected',
                        'reason' => 'outside_fajr_window',
                    ];

                    continue;
                }

                // Checking someone else in is by their live face only (never a PIN or a code).
                $actorIsSupervisor = in_array($actor->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true);
                if (! AttendancePolicy::present($actor, $mosque->id, $campaign->id, $fajrDate, $eval['prayer'], $eval['is_test'], $capUtc)) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'recorder_not_present'];

                    continue;
                }
                $radius = (int) ($grant['radius'] ?? $mosque->geofence_radius_m);
                if (! isset($item['gps_lat'],$item['gps_lng'],$item['gps_utc_ms'],$item['gps_accuracy_m'],$item['is_mock_location'])
                    || $item['is_mock_location'] || $item['gps_accuracy_m'] > min(65, $radius)
                    || abs($item['gps_utc_ms'] - $capUtc->getTimestampMs()) > 120000
                    || $this->prayerTimes->distanceMeters($grant['lat'] ?? $mosque->latitude, $grant['lng'] ?? $mosque->longitude, $item['gps_lat'], $item['gps_lng']) > $radius + min(30, $item['gps_accuracy_m'])) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'recorder_location_invalid'];

                    continue;
                }
                if (empty($item['face_probe_vector'])) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'face_required'];

                    continue;
                }

                // Anti-Face-Swap Guard: Verify probe face is NOT recorder's own face AND NOT reused on another student today!
                $hasLiveFaceMatch = false;
                $faceSimilarity = null;
                $faceProbeHash = null;
                $faceProbeEncrypted = null;

                if (! empty($item['face_probe_vector'])) {
                    $probeVec = array_map('floatval', $item['face_probe_vector']);
                    $liveness = (float) ($item['face_liveness_score'] ?? 0.0);

                    if ($liveness < 0.65) {
                        $assistedResults[] = [
                            'student_id' => $targetStudent->id,
                            'status' => 'rejected',
                            'reason' => 'failed_peer_face_liveness',
                        ];

                        continue;
                    }

                    if (! $this->crypto->isValidFaceVector($probeVec)) {
                        $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'invalid_face_probe'];

                        continue;
                    }
                    $probeCheck = $this->crypto->verifyPeerFaceProbe($actor, $targetStudent, $probeVec);
                    if ($probeCheck['self_substitution']) {
                        if (! $eval['is_test']) {
                            $this->consensus->slashUserTrust($actor, 'face_swap_self_substitution', $mosque->id);
                        }
                        $assistedResults[] = [
                            'student_id' => $targetStudent->id,
                            'status' => 'rejected',
                            'reason' => 'face_swap_self_substitution',
                        ];

                        continue;
                    }

                    $reuseCheck = $this->crypto->checkSameDayFaceReuse($mosque->id, $fajrDate, $targetStudent->id, $probeVec, $targetStudent->biometric?->model_version, $eval['is_test']);
                    if ($reuseCheck['reused']) {
                        if (! $eval['is_test']) {
                            $this->consensus->slashUserTrust($actor, 'face_swap_same_day_reuse', $mosque->id);
                        }
                        $assistedResults[] = [
                            'student_id' => $targetStudent->id,
                            'status' => 'rejected',
                            'reason' => 'face_swap_same_day_reuse',
                        ];

                        continue;
                    }

                    // A regular user can only vouch for someone whose face can actually be compared.
                    // Supervisors may record a child with no enrolled face; that waits for co-signers.
                    if (! $targetStudent->biometric && ! $actorIsSupervisor) {
                        $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'target_face_not_enrolled'];

                        continue;
                    }
                    if ($targetStudent->biometric && ! $probeCheck['matched']) {
                        $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'peer_face_mismatch'];

                        continue;
                    }
                    if ($probeCheck['matched']
                        && $this->crypto->isAmbiguousPeerMatch($mosque->id, $actor, $targetStudent, $probeVec, (float) $probeCheck['similarity'])) {
                        $assistedResults[] = ['student_id' => $targetStudent->id, 'status' => 'rejected', 'reason' => 'peer_face_ambiguous'];

                        continue;
                    }

                    $hasLiveFaceMatch = $probeCheck['matched'];
                    $faceSimilarity = $probeCheck['similarity'];
                    $faceProbeHash = hash('sha3-256', json_encode($probeVec));
                    $faceProbeEncrypted = $this->crypto->encryptVector($probeVec);
                }

                // PINs are no longer accepted for someone else: anyone who learns a friend's PIN
                // could otherwise check them in without them being there.
                $pinVerified = false;

                $isSupervisorFlow = ! empty($item['as_supervisor'])
                    && in_array($actor->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true);

                $checkin = Checkin::firstOrCreate(
                    [
                        'campaign_id' => $campaign->id,
                        'student_id' => $targetStudent->id,
                        'fajr_date' => $fajrDate,
                        'prayer' => $eval['prayer'],
                        'is_test' => (bool) $eval['is_test'],
                    ],
                    [
                        'is_test' => (bool) $eval['is_test'],
                        'mosque_id' => $targetStudent->mosque_id ?? $mosque->id,
                        'checked_in_mosque_id' => $mosque->id,
                        'primary_method' => $isSupervisorFlow ? 'supervisor_direct' : 'peer_assist',
                        'status' => $isSupervisorFlow ? Checkin::STATUS_AWAITING_QUORUM : Checkin::STATUS_PENDING_REVIEW,
                        'is_early' => $eval['is_early'],
                        'synced_at' => now()->utc(),
                    ]
                );

                if (in_array($checkin->status, [Checkin::STATUS_APPROVED, Checkin::STATUS_REJECTED, Checkin::STATUS_DISPUTED], true)) {
                    $assistedResults[] = ['student_id' => $targetStudent->id, 'checkin_id' => $checkin->id, 'status' => $checkin->status];

                    continue;
                }
                CheckinWitness::updateOrCreate(
                    [
                        'checkin_id' => $checkin->id,
                        'witness_user_id' => $actor->id,
                    ],
                    [
                        'witness_trust_snapshot' => $actor->effectiveTrustScore(),
                        'witness_is_absolute' => $actor->hasAbsoluteTrust(),
                        'has_live_face_match' => $hasLiveFaceMatch,
                        'face_similarity' => $faceSimilarity,
                        'face_probe_hash' => $faceProbeHash,
                        'face_probe_encrypted' => $faceProbeEncrypted,
                        'pin_verified' => $pinVerified,
                        'sig_alg' => $validated['sig_alg'] ?? 'ed25519',
                        'captured_at_utc' => $capUtc,
                    ]
                );

                $assistedResults[] = [
                    'checkin_id' => $checkin->id,
                    'student_id' => $targetStudent->id,
                    'face_matched' => $hasLiveFaceMatch,
                    'status' => $checkin->status,
                ];
            }

            // 4. Recompute Mosque Zero-Trust Quorum for every touched Fajr date
            $quorumSummaries = [];
            foreach ($touchedDates as $date => $modes) {
                foreach (array_keys($modes) as $mode) {
                    $run = $this->consensus->recomputeMosqueQuorum($mosque, $campaign, $date, (bool) $mode);
                    $quorumSummaries[$date] = [
                        'status' => $run->status,
                        'main_cluster_size' => $run->main_cluster_size,
                        'cumulative_trust' => $run->cumulative_trust,
                        'sybil_islands_rejected' => $run->sybil_islands_rejected,
                    ];
                }

            }
            // Refresh statuses after quorum evaluation
            if ($selfResult !== null) {
                $freshSelf = Checkin::find($selfResult['checkin_id']);
                if ($freshSelf) {
                    $selfResult['status'] = $freshSelf->status;
                    $selfResult['rejection_reason'] = $freshSelf->rejection_reason;
                    $selfResult['confidence_score'] = $freshSelf->confidence_score;
                    $selfResult['points_awarded'] = $freshSelf->points_awarded;
                    $selfResult['peer_edge_count'] = $freshSelf->peer_edge_count;
                }
            }

            foreach ($assistedResults as &$ar) {
                if (! empty($ar['checkin_id'])) {
                    $fc = Checkin::find($ar['checkin_id']);
                    if ($fc) {
                        $ar['status'] = $fc->status;
                        $ar['cumulative_witness_weight'] = $fc->cumulative_witness_weight;
                        $ar['points_awarded'] = $fc->points_awarded;
                    }
                }
            }

            $result = [
                'synced_at' => now()->utc()->toIso8601String(),
                'self_checkin' => $selfResult,
                'assisted_checkins' => $assistedResults,
                'quorum' => $quorumSummaries,
                'updated_trust_score' => $actor->fresh()->effectiveTrustScore(),
            ];
            DB::table('operation_receipts')->insert(['operation' => $operation, 'actor_id' => $actor->id, 'fingerprint' => hash('sha256', $canonical), 'result' => json_encode($result, JSON_THROW_ON_ERROR), 'created_at' => now()]);

            return response()->json($result);
        }, 3);
    }

    public function todayStatus(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        $mosque = $user->mosque;
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->first();

        if (! $mosque || $mosque->status !== 'active' || ! $campaign) {
            return response()->json(['message' => 'لا توجد حملة نشطة.'], 404);
        }

        $today = CarbonImmutable::now($mosque->timezone)->toDateString();
        $window = $this->prayerTimes->getFajrWindowForDate($mosque, $today, (int) $campaign->checkin_window_minutes);
        $checkin = Checkin::where('campaign_id', $campaign->id)
            ->where('student_id', $user->id)
            ->whereDate('fajr_date', $today)->where('prayer', 'fajr')->where('is_test', $window['is_test'])
            ->first();
        $streak = StreakState::where('student_id', $user->id)->where('campaign_id', $campaign->id)->first();

        return response()->json([
            'fajr_date' => $today,
            'test_mode' => $mosque->isTestModeActive(),
            'window' => [
                'is_test' => $window['is_test'],
                'adhan_local' => $window['adhan_local'],
                'iqamah_local' => $window['iqamah_local'],
                'window_closes_local' => $window['window_closes_local'],
            ],
            'checkin' => $checkin,
            'streak' => $streak,
            'trust_score' => $user->effectiveTrustScore(),
            'is_absolute_trusted' => $user->hasAbsoluteTrust(),
        ]);
    }

    public function requestStreakFreeze(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        $campaign = Campaign::query()->where('status', 'active')->latest('id')->firstOrFail();

        $validated = $request->validate([
            'fajr_date' => ['required', 'date'],
            'reason' => ['required', 'string', 'min:3', 'max:255'],
        ]);

        $date = CarbonImmutable::parse($validated['fajr_date'])->toDateString();
        abort_if(! $campaign->covers($date) || $date > now($user->mosque?->timezone ?? 'Asia/Amman')->toDateString(), 422, 'تاريخ العذر خارج الحملة أو في المستقبل.');
        $validated['fajr_date'] = $date;
        $existing = StreakFreeze::where('student_id', $user->id)->where('campaign_id', $campaign->id)->where('fajr_date', $date)->first();
        if ($existing) {
            return response()->json(['freeze' => $existing], 200);
        }
        $usedThisMonth = StreakFreeze::query()
            ->where('student_id', $user->id)
            ->where('campaign_id', $campaign->id)
            ->whereIn('status', ['pending', 'approved'])
            ->whereYear('fajr_date', CarbonImmutable::parse($validated['fajr_date'])->year)
            ->whereMonth('fajr_date', CarbonImmutable::parse($validated['fajr_date'])->month)
            ->count();

        if ($usedThisMonth >= (int) $campaign->max_freezes_per_month) {
            return response()->json(['message' => 'تجاوزت الحد الشهري المسموح لتجميد السلسلة.'], 422);
        }

        $freeze = StreakFreeze::updateOrCreate(
            [
                'student_id' => $user->id,
                'campaign_id' => $campaign->id,
                'fajr_date' => $validated['fajr_date'],
            ],
            [
                'reason' => $validated['reason'],
                'status' => 'pending',
            ]
        );

        return response()->json(['freeze' => $freeze], 201);
    }

    private function sessionDevice(User $user, ?string $uid = null): ?UserDevice
    {
        $token = $user->currentAccessToken();
        if ($token instanceof PersonalAccessToken && $token->name !== 'admin-web') {
            if ($uid !== null && $uid !== $token->name) {
                return null;
            }
            $uid = $token->name;
        }

        return $uid === null ? $user->activeDevice : $user->devices()->where('is_active', true)->where('device_uid', $uid)->first();
    }

    /**
     * The device signs the raw JSON it queued offline; the request body is that JSON plus the
     * signature fields. Every field that drives a decision must be identical in both.
     */
    private function signedPayloadMatchesBody(string $canonical, Request $request): bool
    {
        $signed = json_decode($canonical, true);
        if (! is_array($signed)) {
            return false;
        }
        foreach (['device_uid', 'mosque_id', 'campaign_id', 'attendance_ticket', 'self_checkin', 'ble_sightings', 'assisted_checkins'] as $key) {
            if (($signed[$key] ?? null) !== $request->input($key)) {
                return false;
            }
        }

        return true;
    }

    /** Records can sync days later, but never before they could have happened. */
    private function captureTimeIsImpossible(CarbonImmutable $capturedUtc, ?array $grant): bool
    {
        $now = CarbonImmutable::now('UTC');

        return $capturedUtc->greaterThan($now->addMinutes(5)) || (! $grant && $capturedUtc->lessThan($now->subDays(30)));
    }
}
