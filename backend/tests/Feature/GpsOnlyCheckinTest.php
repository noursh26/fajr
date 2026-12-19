<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\User;
use App\Services\PrayerTimeService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

/**
 * A worshipper alone in the mosque with one phone (no Bluetooth peer, no QR) can still
 * check in by GPS. The hard gates still apply; absolute trust / test mode approve at once,
 * everyone else waits for a supervisor instead of being rejected.
 */
class GpsOnlyCheckinTest extends TestCase
{
    use RefreshDatabase;

    private Campaign $campaign;

    private Mosque $mosque;

    protected function setUp(): void
    {
        parent::setUp();
        $this->campaign = Campaign::create([
            'name' => 'حملة', 'slug' => 'gps-only', 'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5,
            'quorum_min_devices' => 3, 'checkin_window_minutes' => 30, 'status' => 'active',
        ]);
        $this->mosque = Mosque::create([
            'name' => 'مسجد', 'city' => 'عمّان', 'country' => 'JO', 'latitude' => 31.9539, 'longitude' => 35.9106,
            'geofence_radius_m' => 100, 'timezone' => 'Asia/Amman', 'calc_method' => 'JORDAN',
            'iqamah_offset_min' => 20, 'status' => 'active',
        ]);
    }

    private function user(string $name, string $role = User::ROLE_STUDENT, float $trust = 0.10, bool $absolute = false): User
    {
        return User::create([
            'name' => $name, 'username' => 'u_'.bin2hex(random_bytes(4)), 'role' => $role,
            'mosque_id' => $this->mosque->id, 'pin_hash' => Hash::make('1234'), 'age_group' => User::AGE_HIGH,
            'trust_score' => $trust, 'is_absolute_trusted' => $absolute, 'status' => 'active',
        ]);
    }

    private function fajrTs(): CarbonImmutable
    {
        $today = now($this->mosque->timezone)->toDateString();

        return app(PrayerTimeService::class)->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(8);
    }

    private function gpsOnly(User $u, CarbonImmutable $ts, float $lat = 31.9539, float $lng = 35.9106): array
    {
        $ms = $ts->getTimestampMs();

        return $this->postOutbox($u, [
            'self_checkin' => [
                'gps_lat' => $lat, 'gps_lng' => $lng, 'gps_utc_ms' => $ms, 'monotonic_utc_ms' => $ms,
                'self_face_liveness_score' => 0.95, 'primary_method' => 'gps_only',
            ],
        ])->assertOk()->json();
    }

    public function test_absolute_trusted_user_alone_is_approved_by_gps(): void
    {
        $u = $this->user('موثوق', User::ROLE_COORDINATOR, 1.0, true);
        $this->gpsOnly($u, $this->fajrTs());

        $c = Checkin::where('student_id', $u->id)->firstOrFail();
        $this->assertSame(Checkin::STATUS_APPROVED, $c->status);
        $this->assertSame('gps_only', $c->primary_method);
    }

    public function test_ordinary_user_is_immediately_approved_without_supervisor(): void
    {
        $kid = $this->user('طالب');
        $result = $this->gpsOnly($kid, $this->fajrTs());
        $this->assertSame('approved', $result['self_checkin']['status']);
        $this->assertDatabaseHas('checkins', ['student_id' => $kid->id, 'status' => 'approved', 'location_verified' => true]);
    }

    public function test_gps_only_still_enforces_the_geofence(): void
    {
        $u = $this->user('موثوق بعيد', User::ROLE_COORDINATOR, 1.0, true);
        $this->gpsOnly($u, $this->fajrTs(), 31.9700, 35.9300);

        $c = Checkin::where('student_id', $u->id)->firstOrFail();
        $this->assertSame(Checkin::STATUS_REJECTED, $c->status);
        $this->assertSame('outside_mosque_geofence', $c->rejection_reason);
    }

    public function test_gps_only_in_test_mode_is_approved_and_flagged(): void
    {
        $admin = $this->user('مدير', User::ROLE_SUPER_ADMIN, 1.0, true);
        $admin->update(['email' => 'a@example.test', 'password' => 'AdminPass-123456']);
        $this->actingAs($admin, 'sanctum')->postJson("/api/v1/admin/mosques/{$this->mosque->id}/test-mode", ['minutes' => 30])->assertOk();

        $kid = $this->user('طالب يجرّب', User::ROLE_STUDENT, 0.10);
        $this->gpsOnly($kid, CarbonImmutable::now()->addMinute());

        $c = Checkin::where('student_id', $kid->id)->firstOrFail();
        $this->assertSame(Checkin::STATUS_APPROVED, $c->status);
        $this->assertTrue((bool) $c->is_test);
    }

    /**
     * Regression: indoors before dawn the satellite fix often fails while Bluetooth proves the
     * phone is in the hall. The phone then sends no location; that must not read as "outside
     * the mosque" (it used to send 0,0 or a stale fix from home and was rejected).
     */
    public function test_bluetooth_check_in_without_a_location_fix_is_not_rejected(): void
    {
        $u = $this->user('مصلٍّ داخل المسجد');
        $ms = $this->fajrTs()->getTimestampMs();
        $this->postOutbox($u, [
            'self_checkin' => [
                'gps_lat' => null, 'gps_lng' => null, 'gps_utc_ms' => $ms, 'monotonic_utc_ms' => $ms,
                'self_face_liveness_score' => 0.95, 'primary_method' => 'ble_mesh',
            ],
        ])->assertOk();

        $c = Checkin::where('student_id', $u->id)->firstOrFail();
        $this->assertNotSame(Checkin::STATUS_REJECTED, $c->status);
        $this->assertNull($c->rejection_reason);
        $this->assertNull($c->gps_distance_m);
    }

    public function test_gps_only_without_a_fix_is_rejected_plainly(): void
    {
        $u = $this->user('بلا موقع', User::ROLE_COORDINATOR, 1.0, true);
        $ms = $this->fajrTs()->getTimestampMs();
        $this->postOutbox($u, [
            'self_checkin' => [
                'gps_utc_ms' => $ms, 'monotonic_utc_ms' => $ms,
                'self_face_liveness_score' => 0.95, 'primary_method' => 'gps_only',
            ],
        ])->assertOk();

        $c = Checkin::where('student_id', $u->id)->firstOrFail();
        $this->assertSame(Checkin::STATUS_REJECTED, $c->status);
        $this->assertSame('gps_fix_missing', $c->rejection_reason);
    }

    public function test_offline_pack_contains_the_mosque_boundaries_and_clock_offset(): void
    {
        $student = $this->user('طالب');
        $this->actingAs($student, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')
            ->assertOk()->assertJsonPath('mosque.id', $this->mosque->id)
            ->assertJsonPath('mosque.latitude', 31.9539)
            ->assertJsonPath('mosque.longitude', 35.9106)
            ->assertJsonPath('mosque.utc_offset_minutes', 180)
            ->assertJsonPath('mosque.geofence_radius_m', 100)
            ->assertJsonCount(30, 'fajr_schedule_30d');
    }

    public function test_unsigned_record_gets_401_and_is_not_stored(): void
    {
        $student = $this->user('طالب');
        $this->actingAs($student, 'sanctum')->postJson('/api/v1/sync/outbox', [
            'mosque_id' => $this->mosque->id,
        ])->assertUnauthorized()->assertJsonPath('code', 'DEVICE_SIGNATURE_REQUIRED');
        $this->assertDatabaseCount('checkins', 0);
    }

    public function test_signed_checkin_at_another_mosque_gets_403(): void
    {
        $other = $this->mosque->replicate();
        $other->name = 'مسجد مختلف';
        $other->save();
        $this->postOutbox($this->user('طالب'), ['mosque_id' => $other->id])->assertForbidden();
        $this->assertDatabaseCount('checkins', 0);
    }

    public function test_gps_without_face_verification_is_rejected(): void
    {
        $ms = $this->fajrTs()->getTimestampMs();
        $this->postOutbox($this->user('طالب'), [
            'self_checkin' => [
                'primary_method' => 'gps_only', 'gps_lat' => 31.9539, 'gps_lng' => 35.9106,
                'gps_utc_ms' => $ms, 'monotonic_utc_ms' => $ms,
            ],
        ])->assertOk()->assertJsonPath('self_checkin.rejection_reason', 'failed_face_liveness');
        $this->assertDatabaseHas('checkins', ['status' => 'rejected', 'rejection_reason' => 'failed_face_liveness']);
    }

    public function test_cached_schedule_does_not_make_an_imprecise_modern_fix_eligible(): void
    {
        $ms = $this->fajrTs()->getTimestampMs();
        $student = $this->user('طالب');
        foreach ([['gps_accuracy_m' => 130], ['gps_accuracy_m' => null], ['gps_accuracy_m' => 12, 'is_mock_location' => null]] as $fix) {
            $this->postOutbox($student, [
                'self_checkin' => $fix + [
                    'primary_method' => 'gps_only', 'gps_lat' => 31.9539, 'gps_lng' => 35.9106,
                    'gps_utc_ms' => $ms, 'monotonic_utc_ms' => $ms, 'captured_at_utc_ms' => $ms,
                    'is_mock_location' => false, 'self_face_liveness_score' => 0.95,
                ],
            ])->assertOk()->assertJsonPath('self_checkin.rejection_reason', 'location_accuracy_insufficient');
        }
        $this->assertDatabaseMissing('checkins', ['student_id' => $student->id, 'status' => 'approved']);
    }

    public function test_late_upload_uses_capture_time_and_does_not_duplicate_credit(): void
    {
        $student = $this->user('طالب', User::ROLE_COORDINATOR, 1, true);
        $ts = $this->fajrTs();
        $this->travel(2)->days();
        $first = $this->gpsOnly($student, $ts);
        $retry = $this->gpsOnly($student, $ts);

        $this->assertSame('approved', $first['self_checkin']['status']);
        $this->assertSame($first['self_checkin']['checkin_id'], $retry['self_checkin']['checkin_id']);
        $this->assertSame($first['self_checkin']['points_awarded'], $retry['self_checkin']['points_awarded']);
        $this->assertDatabaseCount('checkins', 1);
    }
}
