<?php

namespace Tests\Feature;

use App\Http\Controllers\Api\V1\PasskeyController;
use App\Models\Mosque;
use App\Models\User;
use App\Models\UserPasskey;
use App\Support\UsernameGenerator;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class UsernameAndPasskeyTest extends TestCase
{
    use RefreshDatabase;

    private function face(int $seed): array
    {
        $vec = [];
        $n = 0.0;
        for ($i = 0; $i < 192; $i++) {
            $v = sin(($i + 1) * ($seed * 1.37)) + cos(($i + 3) * ($seed * 0.71));
            $vec[] = $v;
            $n += $v * $v;
        }

        return array_map(fn ($v) => round($v / sqrt($n), 6), $vec);
    }

    public function test_username_generator_transliterates_arabic_names(): void
    {
        $gen = new UsernameGenerator;
        $this->assertSame('mohammad.a', $gen->base('محمد أحمد'));
        $this->assertSame('abdullah.k', $gen->base('عبد الله خالد'));
        $this->assertSame('sami', $gen->base('سامي'));
        $this->assertSame('fajr', $gen->base('   '));
        $this->assertMatchesRegularExpression('/^yousef\.\d{4}$/', $gen->suggest('يوسف'));
    }

    public function test_suggestion_endpoint_and_registration_without_username(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);

        $this->getJson('/api/v1/auth/username-suggestion?name='.urlencode('عمر سعيد'))
            ->assertOk()
            ->assertJsonPath('username', fn ($u) => (bool) preg_match('/^omar\.s\.\d{4}$/', $u));

        $kp = sodium_crypto_sign_keypair();
        $res = $this->postJson('/api/v1/auth/register', [
            'name' => 'عمر سعيد',
            'pin' => '4821',
            'mosque_id' => $mosque->id,
            'age_group' => 'adult',
            'device_uid' => 'device-wizard-01',
            'platform' => 'android',
            'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey($kp)),
            'face_embedding' => $this->face(17),
            'liveness_score' => 0.93,
            'biometric_consent' => true,
        ])->assertCreated();

        $username = $res->json('user.username');
        $this->assertMatchesRegularExpression('/^omar\.s\.\d{4}$/', $username);
        $this->assertDatabaseHas('users', ['username' => $username]);

        // The generated username works for PIN login right away
        $this->postJson('/api/v1/auth/login', ['identifier' => $username, 'pin' => '4821'])->assertOk();
    }

    public function test_passkey_register_and_one_tap_login_with_single_use_challenges(): void
    {
        $mosque = Mosque::create(['name' => 'مسجد', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $user = User::create(['name' => 'زيد', 'username' => 'zaid.1234', 'role' => User::ROLE_STUDENT, 'mosque_id' => $mosque->id, 'status' => 'active']);

        $passkeyPair = sodium_crypto_sign_keypair();
        $passkeyPub = base64_encode(sodium_crypto_sign_publickey($passkeyPair));
        $sign = fn (string $msg) => base64_encode(sodium_crypto_sign_detached($msg, sodium_crypto_sign_secretkey($passkeyPair)));

        // Register: challenge must be signed by the new key (proof of possession)
        $challenge = $this->actingAs($user, 'sanctum')->postJson('/api/v1/auth/passkeys/options')->assertOk()->json('challenge');

        $this->actingAs($user, 'sanctum')->postJson('/api/v1/auth/passkeys', [
            'challenge' => $challenge,
            'public_key_ed25519' => $passkeyPub,
            'signature' => $sign('wrong-message'),
        ])->assertStatus(422);

        $challenge = $this->actingAs($user, 'sanctum')->postJson('/api/v1/auth/passkeys/options')->json('challenge');
        $credentialId = $this->actingAs($user, 'sanctum')->postJson('/api/v1/auth/passkeys', [
            'challenge' => $challenge,
            'public_key_ed25519' => $passkeyPub,
            'signature' => $sign(PasskeyController::registerMessage($user->id, $challenge)),
            'device_uid' => 'phone-1',
        ])->assertCreated()->json('credential_id');

        $this->actingAs($user, 'sanctum')->getJson('/api/v1/auth/passkeys')->assertOk()->assertJsonCount(1, 'passkeys');
        $this->app['auth']->forgetGuards();

        // Login
        $loginChallenge = $this->postJson('/api/v1/auth/passkey/options', ['credential_id' => $credentialId])->assertOk()->json('challenge');
        $deviceKp = sodium_crypto_sign_keypair();
        $payload = [
            'credential_id' => $credentialId,
            'challenge' => $loginChallenge,
            'signature' => $sign(PasskeyController::loginMessage($credentialId, $loginChallenge)),
            'device_uid' => 'phone-1',
            'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey($deviceKp)),
        ];
        $this->postJson('/api/v1/auth/passkey/login', $payload)
            ->assertOk()
            ->assertJsonPath('user.id', $user->id)
            ->assertJsonStructure(['token', 'ble_ephemeral_seed']);

        // Replay of the same challenge is refused
        $this->postJson('/api/v1/auth/passkey/login', $payload)->assertStatus(401)->assertJsonPath('code', 'PASSKEY_FAILED');

        // A signature from another key is refused
        $c2 = $this->postJson('/api/v1/auth/passkey/options', ['credential_id' => $credentialId])->json('challenge');
        $attacker = sodium_crypto_sign_keypair();
        $this->postJson('/api/v1/auth/passkey/login', [
            'credential_id' => $credentialId,
            'challenge' => $c2,
            'signature' => base64_encode(sodium_crypto_sign_detached(PasskeyController::loginMessage($credentialId, $c2), sodium_crypto_sign_secretkey($attacker))),
        ])->assertStatus(401);

        // Unknown credential still gets a challenge (no user enumeration) but cannot log in
        $c3 = $this->postJson('/api/v1/auth/passkey/options', ['credential_id' => 'does-not-exist'])->assertOk()->json('challenge');
        $this->postJson('/api/v1/auth/passkey/login', ['credential_id' => 'does-not-exist', 'challenge' => $c3, 'signature' => str_repeat('A', 88)])->assertStatus(401);

        $this->assertNotNull(UserPasskey::first()->last_used_at);
        $this->assertDatabaseHas('audit_chain', ['action' => 'passkey_login']);
    }
}
