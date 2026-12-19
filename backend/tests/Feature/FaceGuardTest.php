<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\User;
use App\Models\UserBiometric;
use App\Services\CryptoEnvelopeService;
use App\Services\FaceGuardService;
use App\Services\PrayerTimeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

/** The offline face-check pack, and the server agreeing with the phone's decision. */
class FaceGuardTest extends TestCase
{
    use RefreshDatabase;

    private Mosque $mosque;

    private const MODEL = 'sface_2021dec_int8_flip';

    protected function setUp(): void
    {
        parent::setUp();
        Campaign::create([
            'name' => 'حملة', 'slug' => 'fg', 'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5,
            'quorum_min_devices' => 3, 'checkin_window_minutes' => 30, 'status' => 'active',
        ]);
        $this->mosque = Mosque::create([
            'name' => 'مسجد', 'city' => 'عمّان', 'country' => 'JO', 'latitude' => 31.9539, 'longitude' => 35.9106,
            'geofence_radius_m' => 100, 'timezone' => 'Asia/Amman', 'calc_method' => 'JORDAN',
            'iqamah_offset_min' => 20, 'status' => 'active',
        ]);
    }

    /** @return list<float> */
    private function face(int $seed): array
    {
        $v = array_map(fn ($i) => sin(($i + 1) * ($seed + 1.7)) + 0.01 * $seed, range(0, 127));
        $n = sqrt(array_sum(array_map(fn ($x) => $x * $x, $v)));

        return array_map(fn ($x) => $x / $n, $v);
    }

    private function user(string $name, ?array $face = null): User
    {
        $u = User::create([
            'name' => $name, 'username' => 'u_'.bin2hex(random_bytes(4)), 'role' => User::ROLE_STUDENT,
            'mosque_id' => $this->mosque->id, 'pin_hash' => Hash::make('1234'), 'age_group' => User::AGE_HIGH,
            'short_code' => (string) random_int(1000, 9999), 'trust_score' => 0.5, 'status' => 'active',
        ]);
        if ($face !== null) {
            UserBiometric::create([
                'user_id' => $u->id, 'biometric_uid' => bin2hex(random_bytes(8)),
                'encrypted_centroid_aes256gcm' => app(CryptoEnvelopeService::class)->encryptVector($face),
                'vector_dim' => count($face), 'model_version' => self::MODEL, 'enrolled_samples' => 3, 'enrolled_at' => now(), 'expires_at' => now()->addYear(),
            ]);
        }

        return $u;
    }

    private function assist(User $actor, User $target, array $probe): array
    {
        $today = now($this->mosque->timezone)->toDateString();
        $ts = app(PrayerTimeService::class)->getFajrWindowForDate($this->mosque, $today, 30)['adhan_utc']->addMinutes(5);

        Checkin::firstOrCreate(['student_id' => $actor->id, 'campaign_id' => Campaign::firstOrFail()->id, 'fajr_date' => $today, 'prayer' => 'fajr'], [
            'mosque_id' => $this->mosque->id, 'checked_in_mosque_id' => $this->mosque->id, 'primary_method' => 'gps_only', 'status' => 'approved', 'location_verified' => true, 'monotonic_utc' => $ts->subMinute()]);

        return $this->postOutbox($actor, [
            'assisted_checkins' => [[
                'student_id' => $target->id, 'gps_utc_ms' => $ts->getTimestampMs(), 'gps_accuracy_m' => 8, 'gps_lat' => 31.9539, 'gps_lng' => 35.9106, 'is_mock_location' => false, 'captured_at_utc_ms' => $ts->getTimestampMs(),
                'face_probe_vector' => $probe, 'face_liveness_score' => 0.95,
            ]],
        ])->assertOk()->json('assisted_checkins.0');
    }

    public function test_pack_carries_transformed_templates_never_the_raw_ones(): void
    {
        $me = $this->user('أنا', $this->face(3));
        $friend = $this->user('صديقي', $this->face(1));
        $this->user('بلا وجه');

        $guard = $this->actingAs($me, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('face_guard');

        $this->assertSame('fg1', $guard['version']);
        $this->assertCount(1, $guard['templates'], 'only the signed-in user');
        $tpl = collect($guard['templates'])->firstWhere('id', $me->id)['t'];
        $crypto = app(CryptoEnvelopeService::class);
        $this->assertLessThan(0.5, abs($crypto->cosineSimilarity($tpl, $this->face(3))), 'the raw template is never sent');

        // Same similarity as the raw vectors once the probe gets the same keyed transform.
        $probe = app(FaceGuardService::class)->transform(base64_decode($guard['key']), $this->face(3));
        $this->assertEqualsWithDelta(1.0, $crypto->cosineSimilarity($probe, $tpl), 1e-5);
        $this->assertGreaterThan(now()->getTimestampMs(), $guard['valid_until_utc_ms']);
    }

    public function test_someone_elses_face_is_rejected_and_the_real_face_is_accepted(): void
    {
        $me = $this->user('أنا', $this->face(3));
        $friend = $this->user('صديقي', $this->face(1));

        $this->assertSame('peer_face_mismatch', $this->assist($me, $friend, $this->face(9))['reason']);
        $this->assertSame(0, Checkin::where('student_id', '!=', $me->id)->count());

        $ok = $this->assist($me, $friend, $this->face(1));
        $this->assertArrayNotHasKey('reason', $ok);
        $this->assertTrue($ok['face_matched']);
    }

    public function test_a_face_that_fits_two_members_equally_is_rejected_as_ambiguous(): void
    {
        $me = $this->user('أنا', $this->face(3));
        $a = $this->face(1);
        $b = array_map(fn ($x, $i) => $x + 0.002 * sin($i), $a, array_keys($a));
        $friend = $this->user('صديقي', $a);
        $this->user('شبيهه', $b);

        $this->assertSame('peer_face_ambiguous', $this->assist($me, $friend, $a)['reason']);
        $this->assertSame(0, Checkin::where('student_id', '!=', $me->id)->count());
    }
}
