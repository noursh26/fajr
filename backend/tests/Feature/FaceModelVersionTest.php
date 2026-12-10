<?php

namespace Tests\Feature;

use App\Models\Mosque;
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
}
