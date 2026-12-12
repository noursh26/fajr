<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use App\Models\UserDevice;
use App\Services\CryptoEnvelopeService;
use App\Services\PostQuantumAuditService;
use App\Services\PrayerTimeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class FajrZeroTrustTest extends TestCase
{
    use RefreshDatabase;

    private Campaign $campaign;
    private Mosque $mosque;

    protected function setUp(): void
    {
        parent::setUp();

        $this->campaign = Campaign::create([
            'name' => 'حملة اختبار',
            'slug' => 'test-campaign',
            'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(),
            'points_base' => 10,
            'points_early' => 5,
            'quorum_min_devices' => 3,
            'checkin_window_minutes' => 30,
            'status' => 'active',
        ]);

        $this->mosque = Mosque::create([
            'name' => 'مسجد الاختبار',
            'city' => 'عمّان',
            'country' => 'JO',
            'latitude' => 31.9539,
            'longitude' => 35.9106,
            'geofence_radius_m' => 100,
            'timezone' => 'Asia/Amman',
            'calc_method' => 'JORDAN',
            'iqamah_offset_min' => 20,
            'status' => 'active',
        ]);
    }

    private function createUserWithDevice(string $name, string $role = User::ROLE_STUDENT, float $trust = 0.10, bool $absolute = false): array
    {
        $crypto = app(CryptoEnvelopeService::class);
        $user = User::create([
            'name' => $name,
            'username' => 'u_'.bin2hex(random_bytes(4)),
            'role' => $role,
            'mosque_id' => $this->mosque->id,
            'pin_hash' => Hash::make('1234'),
            'age_group' => User::AGE_HIGH,
            'trust_score' => $trust,
            'is_absolute_trusted' => $absolute,
            'status' => 'active',
        ]);

        $kp = sodium_crypto_sign_keypair();
        $seed = $crypto->generateDeviceBleSeed();
        $device = UserDevice::create([
            'user_id' => $user->id,
            'device_uid' => 'dev-'.$user->id,
            'platform' => 'android',
            'sig_alg' => 'ed25519',
            'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey($kp)),
            'ble_ephemeral_seed_encrypted' => $crypto->encryptSeed($seed),
            'is_active' => true,
        ]);

        return [$user, $device, $seed];
    }

    public function test_zero_trust_mutual_ble_quorum_approves_main_cluster_and_rejects_sybil_island(): void
    {
        $prayer = app(PrayerTimeService::class);
        $crypto = app(CryptoEnvelopeService::class);

        $today = now($this->mosque->timezone)->toDateString();
        $window = $prayer->getFajrWindowForDate($this->mosque, $today, 30);
        $validTs = $window['adhan_utc']->addMinutes(10);
        $slot = intdiv($validTs->getTimestamp(), CryptoEnvelopeService::BLE_SLOT_SECONDS);

        // 3 honest Zero-Trust students (T=0.10 each) in Main Mosque Cluster
        [$s1, , $seed1] = $this->createUserWithDevice('الطالب 1');
        [$s2, , $seed2] = $this->createUserWithDevice('الطالب 2');
        [$s3, , $seed3] = $this->createUserWithDevice('الطالب 3');

        // 2 Sybil cheaters in a separate room (0 edges to s1/s2/s3!)
        [$c1, , $seedC1] = $this->createUserWithDevice('غشاش 1');
        [$c2, , $seedC2] = $this->createUserWithDevice('غشاش 2');

        $uuid1 = $crypto->generateBleUuid($seed1, $this->mosque->id, $s1->id, $slot);
        $uuid2 = $crypto->generateBleUuid($seed2, $this->mosque->id, $s2->id, $slot);
        $uuid3 = $crypto->generateBleUuid($seed3, $this->mosque->id, $s3->id, $slot);
        $uuidC1 = $crypto->generateBleUuid($seedC1, $this->mosque->id, $c1->id, $slot);
        $uuidC2 = $crypto->generateBleUuid($seedC2, $this->mosque->id, $c2->id, $slot);

        $baseSelf = [
            'gps_lat' => 31.9540,
            'gps_lng' => 35.9107,
            'gps_utc_ms' => $validTs->getTimestampMs(),
            'monotonic_utc_ms' => $validTs->getTimestampMs(),
            'self_face_liveness_score' => 0.95,
        ];

        // Sync honest cluster (mutually saw each other!)
        $this->actingAs($s1, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuid2, 'rssi' => -65, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
                ['observed_ephemeral_token' => $uuid3, 'rssi' => -68, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $this->actingAs($s2, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuid1, 'rssi' => -66, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
                ['observed_ephemeral_token' => $uuid3, 'rssi' => -70, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $res3 = $this->actingAs($s3, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuid1, 'rssi' => -64, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
                ['observed_ephemeral_token' => $uuid2, 'rssi' => -67, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        // Honest cluster reaches Cold-Start Quorum & approves all 3 + grows trust gradually!
        $this->assertEquals('approved', $res3->json('self_checkin.status'));
        $this->assertEquals(15, $res3->json('self_checkin.points_awarded')); // 10 base + 5 early
        $this->assertGreaterThan(0.10, $s1->fresh()->effectiveTrustScore());

        // Now sync the 2 isolated Sybil cheaters who only saw each other!
        $this->actingAs($c1, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuidC2, 'rssi' => -55, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $resC2 = $this->actingAs($c2, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuidC1, 'rssi' => -56, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        // Isolated Sybil island is REJECTED & trust slashed to 0.0!
        $this->assertEquals('rejected', $resC2->json('self_checkin.status'));
        $this->assertEquals(0.0, $c2->fresh()->effectiveTrustScore());
    }

    public function test_anti_face_swap_blocks_duplicate_enrollment_and_self_substitution(): void
    {
        [$s1] = $this->createUserWithDevice('أحمد');
        [$s2] = $this->createUserWithDevice('عمر');

        $vecA = [];
        for ($i = 0; $i < 64; $i++) {
            $vecA[] = round(sin(($i + 1) * 0.73) / 6.0, 6);
        }

        // s1 enrolls face A -> succeeds
        $this->actingAs($s1, 'sanctum')->postJson('/api/v1/auth/biometric/enroll', [
            'centroid_vector' => $vecA,
        ])->assertOk();

        // s2 tries to enroll the EXACT same face A -> 409 blocked!
        $this->actingAs($s2, 'sanctum')->postJson('/api/v1/auth/biometric/enroll', [
            'centroid_vector' => $vecA,
        ])->assertStatus(409)->assertJsonPath('code', 'DUPLICATE_FACE_IN_MOSQUE');

        // s1 tries to check in s2 using s1's OWN face -> rejected + s1 trust slashed!
        $prayer = app(PrayerTimeService::class);
        $today = now($this->mosque->timezone)->toDateString();
        $validTs = $prayer->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(5);

        $res = $this->actingAs($s1, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'assisted_checkins' => [
                [
                    'student_id' => $s2->id,
                    'captured_at_utc_ms' => $validTs->getTimestampMs(),
                    'face_probe_vector' => $vecA,
                    'face_liveness_score' => 0.95,
                ],
            ],
        ])->assertOk();

        $this->assertEquals('face_swap_self_substitution', $res->json('assisted_checkins.0.reason'));
        $this->assertEquals(0.0, $s1->fresh()->effectiveTrustScore());
    }

    public function test_low_trust_supervisor_requires_present_cosigners_and_high_trust_emits_transparency(): void
    {
        $prayer = app(PrayerTimeService::class);
        $today = now($this->mosque->timezone)->toDateString();
        $validTs = $prayer->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(8);

        [$supLow1] = $this->createUserWithDevice('مشرف 1', User::ROLE_COORDINATOR, 0.55);
        [$supLow2] = $this->createUserWithDevice('مشرف 2', User::ROLE_COORDINATOR, 0.50);
        [$supAbsent] = $this->createUserWithDevice('مشرف غائب', User::ROLE_COORDINATOR, 0.60);
        [$kid] = $this->createUserWithDevice('طفل ابتدائي', User::ROLE_STUDENT, 0.10);

        // Mark supLow1 & supLow2 present today (supAbsent is NOT present today!)
        foreach ([$supLow1, $supLow2] as $presentSup) {
            Checkin::create([
                'campaign_id' => $this->campaign->id,
                'student_id' => $presentSup->id,
                'mosque_id' => $this->mosque->id,
                'checked_in_mosque_id' => $this->mosque->id,
                'fajr_date' => $today,
                'primary_method' => 'ble_mesh',
                'status' => Checkin::STATUS_APPROVED,
            ]);
        }

        // Low-trust supervisor 1 records kid -> awaits quorum (0.55 < 1.00)
        $res1 = $this->actingAs($supLow1, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'assisted_checkins' => [
                // Live face of the child (no enrolled face to compare with, so it waits for co-signers).
                ['student_id' => $kid->id, 'captured_at_utc_ms' => $validTs->getTimestampMs(), 'as_supervisor' => true,
                    'face_probe_vector' => array_map(fn ($i) => sin($i * 0.37), range(0, 127)), 'face_liveness_score' => 0.95],
            ],
        ])->assertOk();

        $checkinId = $res1->json('assisted_checkins.0.checkin_id');
        $this->assertEquals('awaiting_quorum', $res1->json('assisted_checkins.0.status'));

        // Absent supervisor tries to co-sign -> 403 FORBIDDEN!
        $this->actingAs($supAbsent, 'sanctum')->postJson('/api/v1/supervisor/co-sign', [
            'checkin_id' => $checkinId,
        ])->assertStatus(403)->assertJsonPath('code', 'SUPERVISOR_NOT_PRESENT_TODAY');

        // Present supervisor 2 co-signs -> 0.55 + 0.50 = 1.05 >= 1.00 -> AUTO APPROVED + Transparency broadcast!
        $res2 = $this->actingAs($supLow2, 'sanctum')->postJson('/api/v1/supervisor/co-sign', [
            'checkin_id' => $checkinId,
        ])->assertOk();

        $this->assertEquals('approved', $res2->json('status'));
        $this->assertTrue(SupervisorTransparencyEvent::where('checkin_id', $checkinId)->where('action_type', 'quorum_cosign_completed')->exists());
    }

    public function test_super_admin_absolute_trust_override_is_signed_with_mldsa65_pqc_audit_chain(): void
    {
        [$admin] = $this->createUserWithDevice('سوبر أدمن', User::ROLE_SUPER_ADMIN, 1.0, true);
        [$imam] = $this->createUserWithDevice('الإمام', User::ROLE_COORDINATOR, 0.10, false);

        $res = $this->actingAs($admin, 'sanctum')->postJson("/api/v1/admin/users/{$imam->id}/trust-override", [
            'is_absolute_trusted' => true,
            'reason' => 'إمام المسجد الموثوق مطلقاً',
        ])->assertOk();

        $this->assertTrue($res->json('user.is_absolute_trusted'));
        $this->assertEquals(1.0, $res->json('user.effective_trust_score'));
        $this->assertEquals('ML-DSA-65', $res->json('pqc_alg'));

        // Also verify manual trust boost logs `manual_trust_boost` (not `absolute_trust_toggle`)
        [$sup] = $this->createUserWithDevice('منسق', User::ROLE_COORDINATOR, 0.30, false);
        $this->actingAs($admin, 'sanctum')->postJson("/api/v1/admin/users/{$sup->id}/trust-override", [
            'trust_score' => 0.70,
            'is_absolute_trusted' => false,
            'reason' => 'تعديل موثوقية يدوي',
        ])->assertOk();
        $this->assertDatabaseHas('audit_chain', ['action' => 'manual_trust_boost', 'subject_id' => $sup->id]);

        // Cryptographically verify the entire SHA3-256 + ML-DSA-65 Post-Quantum audit chain!
        $verification = app(PostQuantumAuditService::class)->verifyChain();
        $this->assertTrue($verification['valid']);
        $this->assertGreaterThanOrEqual(2, $verification['checked']);
    }

    public function test_strict_30_minute_fajr_window_rejects_late_checkin(): void
    {
        $prayer = app(PrayerTimeService::class);
        $today = now($this->mosque->timezone)->toDateString();
        $lateTs = $prayer->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(40);

        [$s1] = $this->createUserWithDevice('متأخر');

        $res = $this->actingAs($s1, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'self_checkin' => [
                'gps_lat' => 31.9540,
                'gps_lng' => 35.9107,
                'gps_utc_ms' => $lateTs->getTimestampMs(),
                'monotonic_utc_ms' => $lateTs->getTimestampMs(),
                'self_face_liveness_score' => 0.95,
            ],
        ])->assertOk();

        $this->assertEquals('rejected', $res->json('self_checkin.status'));
        $this->assertEquals('outside_30min_fajr_window', $res->json('self_checkin.rejection_reason'));
    }
}
