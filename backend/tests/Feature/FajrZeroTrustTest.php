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
            'age_group' => User::AGE_HIGH, 'parental_consent_at' => now(),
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

    public function test_mutual_ble_quorum_waits_for_late_links_without_punishing_an_isolated_group(): void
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

        // The second room has no indoor GPS fix: only the device quorum can vouch for it.
        $roomSelf = ['gps_utc_ms' => $validTs->getTimestampMs(), 'monotonic_utc_ms' => $validTs->getTimestampMs(), 'self_face_liveness_score' => 0.95];

        // Sync honest cluster (mutually saw each other!)
        $this->postOutbox($s1, [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuid2, 'rssi' => -65, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
                ['observed_ephemeral_token' => $uuid3, 'rssi' => -68, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $this->postOutbox($s2, [
            'self_checkin' => $baseSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuid1, 'rssi' => -66, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
                ['observed_ephemeral_token' => $uuid3, 'rssi' => -70, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $res3 = $this->postOutbox($s3, [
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
        $this->postOutbox($c1, [
            'self_checkin' => $roomSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuidC2, 'rssi' => -55, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $resC2 = $this->postOutbox($c2, [
            'self_checkin' => $roomSelf,
            'ble_sightings' => [
                ['observed_ephemeral_token' => $uuidC1, 'rssi' => -56, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ],
        ])->assertOk();

        $this->assertSame(Checkin::STATUS_PROVISIONAL, $resC2->json('self_checkin.status'));
        $this->assertSame(0, $resC2->json('self_checkin.points_awarded'));
        $this->assertNull($c2->fresh()->slashed_until);
        $this->assertEquals($c2->effectiveTrustScore(), $c2->fresh()->effectiveTrustScore());

        // The second room's link arrives after the prayer window has closed.
        $this->travel(2)->hours();
        foreach ([[$s1, $uuidC1], [$c1, $uuid1]] as [$observer, $uuid]) {
            $this->postOutbox($observer, ['ble_sightings' => [
                ['observed_ephemeral_token' => $uuid, 'rssi' => -72, 'time_slot' => $slot, 'observed_at_utc_ms' => $validTs->getTimestampMs()],
            ]])->assertOk();
        }
        $this->assertDatabaseHas('checkins', ['student_id' => $c2->id, 'status' => 'approved', 'points_awarded' => 15]);
    }

    public function test_anti_face_swap_blocks_duplicate_enrollment_and_self_substitution(): void
    {
        [$s1] = $this->createUserWithDevice('أحمد');
        [$s2] = $this->createUserWithDevice('عمر');

        $vecA = [];
        for ($i = 0; $i < 192; $i++) {
            $vecA[] = round(sin(($i + 1) * 0.73) / 6.0, 6);
        }

        // s1 enrolls face A -> succeeds
        $this->actingAs($s1, 'sanctum')->postJson('/api/v1/auth/biometric/enroll', [
            'pin' => '1234', 'liveness_score' => 0.93, 'centroid_vector' => $vecA,
        ])->assertOk();

        // s2 tries to enroll the EXACT same face A -> 409 blocked!
        $this->actingAs($s2, 'sanctum')->postJson('/api/v1/auth/biometric/enroll', [
            'pin' => '1234', 'liveness_score' => 0.93, 'centroid_vector' => $vecA,
        ])->assertStatus(409)->assertJsonPath('code', 'DUPLICATE_FACE_IN_MOSQUE');

        // s1 tries to check in s2 using s1's OWN face -> rejected + s1 trust slashed!
        $prayer = app(PrayerTimeService::class);
        $today = now($this->mosque->timezone)->toDateString();
        $validTs = $prayer->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(5);

        Checkin::firstOrCreate(['student_id' => $s1->id, 'campaign_id' => Campaign::firstOrFail()->id, 'fajr_date' => $today, 'prayer' => 'fajr'], [
            'mosque_id' => $this->mosque->id, 'checked_in_mosque_id' => $this->mosque->id, 'primary_method' => 'gps_only', 'status' => 'approved', 'location_verified' => true, 'monotonic_utc' => $validTs->subMinute()]);
        $res = $this->postOutbox($s1, [
            'assisted_checkins' => [
                [
                    'student_id' => $s2->id,
                    'gps_utc_ms' => $validTs->getTimestampMs(), 'gps_accuracy_m' => 8, 'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'is_mock_location' => false, 'captured_at_utc_ms' => $validTs->getTimestampMs(),
                    'face_probe_vector' => $vecA,
                    'face_liveness_score' => 0.95,
                ],
            ],
        ])->assertOk();

        $this->assertEquals('face_swap_self_substitution', $res->json('assisted_checkins.0.reason'));
        $this->assertEquals(0.0, $s1->fresh()->effectiveTrustScore());
    }

    public function test_supervisor_needs_own_attendance_and_current_position_to_register_a_child(): void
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
                'student_id' => $presentSup->id, 'monotonic_utc' => $validTs->subMinute(), 'prayer' => 'fajr',
                'mosque_id' => $this->mosque->id,
                'checked_in_mosque_id' => $this->mosque->id,
                'fajr_date' => $today,
                'primary_method' => 'ble_mesh',
                'status' => Checkin::STATUS_APPROVED,
            ]);
        }

        // Low-trust supervisor 1 records kid -> awaits quorum (0.55 < 1.00)
        $res1 = $this->postOutbox($supLow1, [
            'assisted_checkins' => [
                // A present supervisor can assist a student without an enrolled template.
                ['student_id' => $kid->id, 'gps_utc_ms' => $validTs->getTimestampMs(), 'gps_accuracy_m' => 8, 'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'is_mock_location' => false, 'captured_at_utc_ms' => $validTs->getTimestampMs(), 'as_supervisor' => true,
                    'face_probe_vector' => array_map(fn ($i) => sin($i * 0.37), range(0, 127)), 'face_liveness_score' => 0.95],
            ],
        ])->assertOk();

        $this->assertSame('approved', $res1->json('assisted_checkins.0.status'));
        $item = ['student_id' => $kid->id, 'captured_at_utc_ms' => $validTs->getTimestampMs(), 'as_supervisor' => true];
        $this->postOutbox($supAbsent, ['assisted_checkins' => [$item]])->assertOk()->assertJsonPath('assisted_checkins.0.reason', 'recorder_not_present');
        $this->postOutbox($supLow2, ['assisted_checkins' => [$item]])->assertOk()->assertJsonPath('assisted_checkins.0.reason', 'recorder_location_invalid');
        $this->assertTrue(SupervisorTransparencyEvent::where('checkin_id', $res1->json('assisted_checkins.0.checkin_id'))->exists());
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

        $res = $this->postOutbox($s1, [
            'self_checkin' => [
                'gps_lat' => 31.9540,
                'gps_lng' => 35.9107,
                'gps_utc_ms' => $lateTs->getTimestampMs(),
                'monotonic_utc_ms' => $lateTs->getTimestampMs(),
                'self_face_liveness_score' => 0.95,
            ],
        ])->assertOk();

        $this->assertEquals('rejected', $res->json('self_checkin.status'));
        $this->assertEquals('outside_fajr_window', $res->json('self_checkin.rejection_reason'));
    }
}
