<?php

namespace Tests\Feature;

use App\Models\Mosque;
use App\Services\CryptoEnvelopeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class FaceModelVersionTest extends TestCase
{
    use RefreshDatabase;

    /** Unit vector with a shared component (weight $shared) plus a personal component. */
    private function vector(int $seed, float $shared): array
    {
        $vec = [];
        $n = 0.0;
        for ($i = 0; $i < 192; $i++) {
            $common = sin(($i + 1) * 0.37);
            $personal = sin(($i + 1) * ($seed * 1.37)) + cos(($i + 3) * ($seed * 0.71));
            $v = $shared * $common + (1 - $shared) * $personal;
            $vec[] = $v;
            $n += $v * $v;
        }

        return array_map(fn ($v) => round($v / sqrt($n), 6), $vec);
    }

    private function register(Mosque $mosque, string $device, array $face, string $model): \Illuminate\Testing\TestResponse
    {
        $kp = sodium_crypto_sign_keypair();

        return $this->postJson('/api/v1/auth/register', [
            'name' => 'طالب تجريبي',
            'pin' => '4821',
            'mosque_id' => $mosque->id,
            'age_group' => 'adult',
            'device_uid' => $device,
            'platform' => 'android',
            'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey($kp)),
            'face_embedding' => $face,
            'liveness_score' => 0.92,
            'biometric_consent' => true,
            'model_version' => $model,
        ]);
    }

    private function cos(array $a, array $b): float
    {
        $d = 0.0;
        foreach ($a as $i => $v) {
            $d += $v * $b[$i];
        }

        return $d;
    }

    public function test_geometry_vectors_use_strict_threshold_so_similar_people_are_not_blocked(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $a = $this->vector(3, 0.8);
        $b = $this->vector(11, 0.8);
        $sim = $this->cos($a, $b);
        $this->assertGreaterThan(0.72, $sim, 'fixture should exceed the learned-model threshold');
        $this->assertLessThan(0.985, $sim);

        $this->register($mosque, 'geo-device-1', $a, 'mlkit_geometry_v1')->assertCreated();
        $this->register($mosque, 'geo-device-2', $b, 'mlkit_geometry_v1')->assertCreated();

        // The exact same geometry face is still blocked.
        $this->register($mosque, 'geo-device-3', $a, 'mlkit_geometry_v1')
            ->assertStatus(409)->assertJsonPath('code', 'DUPLICATE_FACE_REGISTERED');
    }

    public function test_learned_model_vectors_keep_the_standard_threshold(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $this->register($mosque, 'model-device-1', $this->vector(3, 0.8), 'edgeface_xxs_192')->assertCreated();
        $this->register($mosque, 'model-device-2', $this->vector(11, 0.8), 'edgeface_xxs_192')
            ->assertStatus(409)->assertJsonPath('code', 'DUPLICATE_FACE_REGISTERED');
    }

    public function test_vectors_from_different_models_are_never_compared(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $same = $this->vector(5, 0.2);
        $this->register($mosque, 'mixed-device-1', $same, 'edgeface_xxs_192')->assertCreated();
        $this->register($mosque, 'mixed-device-2', $same, 'mlkit_geometry_v1')->assertCreated();
    }

    /**
     * Two 128-d unit vectors (SFace size) whose cosine similarity is exactly $cos.
     *
     * @return array{0: list<float>, 1: list<float>}
     */
    private function pair(int $seed, float $cos): array
    {
        $a = [];
        $e = [];
        for ($i = 0; $i < 128; $i++) {
            $a[] = sin(($i + 1) * 0.61 * $seed) + 0.3 * cos($i * 1.7);
            $e[] = cos(($i + 2) * 1.13 * $seed) - 0.2 * sin($i * 0.9);
        }
        $norm = fn (array $v) => sqrt(array_sum(array_map(fn ($x) => $x * $x, $v)));
        $na = $norm($a);
        $a = array_map(fn ($x) => $x / $na, $a);
        $dot = array_sum(array_map(fn ($x, $y) => $x * $y, $a, $e));
        $e = array_map(fn ($x, $y) => $x - $dot * $y, $e, $a); // orthogonal to a
        $ne = $norm($e);
        $e = array_map(fn ($x) => $x / $ne, $e);
        $sin = sqrt(1 - $cos * $cos);
        $b = array_map(fn ($x, $y) => $cos * $x + $sin * $y, $a, $e);

        return [$a, $b];
    }

    public function test_sface_strangers_register_but_the_same_person_is_blocked(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $model = 'sface_2021dec_int8_flip';

        [$a, $stranger] = $this->pair(3, 0.30); // typical for two different people
        $this->register($mosque, 'sface-1', $a, $model)->assertCreated();
        $this->register($mosque, 'sface-2', $stranger, $model)->assertCreated();

        [, $sameFace] = $this->pair(3, 0.62); // the first person again, new capture
        $this->register($mosque, 'sface-3', $sameFace, $model)
            ->assertStatus(409)->assertJsonPath('code', 'DUPLICATE_FACE_REGISTERED');
    }

    public function test_sface_one_to_n_lookup_uses_the_model_threshold(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $model = 'sface_2021dec_int8_flip';
        [$enrolled, $probe] = $this->pair(7, 0.6); // genuine, below the old fixed 0.72 floor
        $this->register($mosque, 'sface-lookup', $enrolled, $model)->assertCreated();

        $crypto = app(CryptoEnvelopeService::class);
        $this->assertSame(0.48, $crypto->uniqueThreshold($model));
        $this->assertSame(0.40, $crypto->matchThreshold($model));
        $this->assertTrue($crypto->identifyUserByFace($probe, null, null, $model)['matched']);

        [, $other] = $this->pair(7, 0.3);
        $this->assertFalse($crypto->identifyUserByFace($other, null, null, $model)['matched']);
    }

    public function test_vectors_of_different_lengths_never_match(): void
    {
        $crypto = app(CryptoEnvelopeService::class);
        $short = array_fill(0, 128, 0.1);
        $long = array_merge($short, array_fill(0, 64, 0.1));
        $this->assertSame(0.0, $crypto->cosineSimilarity($short, $long));
        $this->assertEqualsWithDelta(1.0, $crypto->cosineSimilarity($short, $short), 1e-9);
    }
}
