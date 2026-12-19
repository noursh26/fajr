<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\User;
use App\Services\PrayerTimeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

/** Checking a friend in is by their live face only, and members' codes stay private. */
class AssistFaceOnlyTest extends TestCase
{
    use RefreshDatabase;

    private Mosque $mosque;

    protected function setUp(): void
    {
        parent::setUp();
        Campaign::create([
            'name' => 'حملة', 'slug' => 'assist', 'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5,
            'quorum_min_devices' => 3, 'checkin_window_minutes' => 30, 'status' => 'active',
        ]);
        $this->mosque = Mosque::create([
            'name' => 'مسجد', 'city' => 'عمّان', 'country' => 'JO', 'latitude' => 31.9539, 'longitude' => 35.9106,
            'geofence_radius_m' => 100, 'timezone' => 'Asia/Amman', 'calc_method' => 'JORDAN',
            'iqamah_offset_min' => 20, 'status' => 'active',
        ]);
    }

    private function user(string $name, string $role = User::ROLE_STUDENT): User
    {
        return User::create([
            'name' => $name, 'username' => 'u_'.bin2hex(random_bytes(4)), 'role' => $role,
            'mosque_id' => $this->mosque->id, 'pin_hash' => Hash::make('1234'), 'age_group' => User::AGE_HIGH,
            'short_code' => (string) random_int(1000, 9999), 'trust_score' => 0.5, 'status' => 'active',
        ]);
    }

    private function assist(User $actor, User $target, array $extra): array
    {
        $today = now($this->mosque->timezone)->toDateString();
        $ts = app(PrayerTimeService::class)->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(5);

        Checkin::firstOrCreate(['student_id' => $actor->id, 'campaign_id' => Campaign::firstOrFail()->id, 'fajr_date' => $today, 'prayer' => 'fajr'], [
            'mosque_id' => $this->mosque->id, 'checked_in_mosque_id' => $this->mosque->id, 'primary_method' => 'gps_only', 'status' => 'approved', 'location_verified' => true, 'monotonic_utc' => $ts->subMinute()]);

        return $this->postOutbox($actor, [
            'assisted_checkins' => [array_merge(['student_id' => $target->id, 'gps_utc_ms' => $ts->getTimestampMs(), 'gps_accuracy_m' => 8, 'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'is_mock_location' => false, 'captured_at_utc_ms' => $ts->getTimestampMs()], $extra)],
        ])->assertOk()->json('assisted_checkins.0');
    }

    public function test_supervisor_needs_earlier_self_checkin_and_a_fresh_fix_inside_the_mosque(): void
    {
        $actor = $this->user('مشرف', User::ROLE_COORDINATOR);
        $target = $this->user('الطالب');
        $ts = app(PrayerTimeService::class)->getFajrWindowForDate($this->mosque, now('Asia/Amman')->toDateString(), 30)['adhan_utc']->addMinutes(5);
        $face = array_map(fn ($i) => round(sin(($i + 1) * 0.41) / 6.0, 6), range(0, 64));
        $body = ['student_id' => $target->id, 'as_supervisor' => true, 'gps_utc_ms' => $ts->getTimestampMs(),
            'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'gps_accuracy_m' => 8, 'is_mock_location' => false,
            'captured_at_utc_ms' => $ts->getTimestampMs(), 'face_liveness_score' => 0.95, 'face_probe_vector' => $face];
        $this->postOutbox($actor, ['assisted_checkins' => [$body]])->assertOk()->assertJsonPath('assisted_checkins.0.reason', 'recorder_not_present');
        foreach ([['gps_lat' => 32.5], ['gps_utc_ms' => $ts->subMinutes(4)->getTimestampMs()], ['is_mock_location' => true]] as $change) {
            $this->assertSame('recorder_location_invalid', $this->assist($actor, $target, $change + $body)['reason']);
        }
        $this->assertDatabaseMissing('checkins', ['student_id' => $target->id]);
        // A new capture after the recorder's check-in is distinct from the first request.
        $this->assertSame('approved', $this->assist($actor, $target, ['captured_at_utc_ms' => $ts->addSecond()->getTimestampMs()] + $body)['status']);
    }

    public function test_a_friend_cannot_be_checked_in_with_a_pin_or_without_a_face(): void
    {
        $me = $this->user('أنا');
        $friend = $this->user('صديقي');

        $this->assertSame('face_required', $this->assist($me, $friend, ['pin' => '1234'])['reason']);
        $this->assertSame('face_required', $this->assist($me, $friend, [])['reason']);
        $this->assertSame(0, Checkin::where('student_id', '!=', $me->id)->count());
    }

    public function test_a_friend_without_an_enrolled_face_cannot_be_vouched_for_by_a_regular_user(): void
    {
        $me = $this->user('أنا');
        $friend = $this->user('صديقي');
        $face = array_map(fn ($i) => round(sin(($i + 1) * 0.41) / 6.0, 6), range(0, 63));

        $this->assertSame('target_face_not_enrolled', $this->assist($me, $friend, ['face_probe_vector' => $face, 'face_liveness_score' => 0.95])['reason']);
        $this->assertSame(0, Checkin::where('student_id', '!=', $me->id)->count());
    }

    public function test_member_codes_are_only_sent_to_supervisors(): void
    {
        $student = $this->user('طالب');
        $supervisor = $this->user('مشرف', User::ROLE_COORDINATOR);

        $codes = collect($this->actingAs($student, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('mosque_roster'))->pluck('short_code');
        $this->assertTrue($codes->every(fn ($c) => $c === null), 'a regular user never receives anyone\'s code');

        $codes = collect($this->actingAs($supervisor, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('mosque_roster'))->pluck('short_code');
        $this->assertTrue($codes->filter()->isNotEmpty());
    }

    public function test_a_capture_time_in_the_future_is_refused(): void
    {
        $me = $this->user('أنا');
        $friend = $this->user('صديقي');
        $tomorrow = now($this->mosque->timezone)->addDay()->toDateString();
        $ts = app(PrayerTimeService::class)->getFajrWindowForDate($this->mosque, $tomorrow, 30)['adhan_utc']->addMinutes(5);

        $res = $this->postOutbox($me, [
            'assisted_checkins' => [['student_id' => $friend->id, 'captured_at_utc_ms' => $ts->getTimestampMs(), 'face_probe_vector' => array_fill(0, 64, 0.1), 'face_liveness_score' => 0.95]],
            'self_checkin' => [
                'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'gps_utc_ms' => $ts->getTimestampMs(),
                'monotonic_utc_ms' => $ts->getTimestampMs(), 'primary_method' => 'gps_only',
            ],
        ])->assertOk();

        $this->assertSame('capture_time_invalid', $res->json('assisted_checkins.0.reason'));
        $this->assertSame('rejected', $res->json('self_checkin.status'));
        $this->assertSame(0, Checkin::where('status', '!=', 'rejected')->count());
    }

    public function test_a_member_cannot_identify_people_by_face(): void
    {
        $student = $this->user('طالب');
        $face = array_map(fn ($i) => round(sin(($i + 1) * 0.41) / 6.0, 6), range(0, 127));
        $this->actingAs($student, 'sanctum')
            ->postJson('/api/v1/auth/identify-face', ['face_embedding' => $face, 'liveness_score' => 0.9])
            ->assertForbidden();
    }
}
