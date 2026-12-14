<?php

namespace Tests;

use App\Models\User;
use App\Services\CryptoEnvelopeService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\TestCase as BaseTestCase;
use Illuminate\Testing\TestResponse;

abstract class TestCase extends BaseTestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        // Tests build "today's Fajr" from the clock, and the server refuses captures from the
        // future. Pin the clock to midday in Amman (after Fajr) so a run at night behaves the
        // same as one in the afternoon. FAJR_TEST_NOW overrides it.
        $at = getenv('FAJR_TEST_NOW');
        $this->travelTo($at
            ? CarbonImmutable::parse($at)
            : CarbonImmutable::now('Asia/Amman')->setTime(12, 0)->utc());
    }

    /** Sign fixture records just as the phone does, preserving any BLE seed under test. */
    protected function postOutbox(User $user, array $body): TestResponse
    {
        $keyPair = sodium_crypto_sign_keypair();
        $device = $user->activeDevice()->first();
        if (! $device) {
            $crypto = app(CryptoEnvelopeService::class);
            $device = $user->devices()->make([
                'device_uid' => 'test-device-'.$user->id,
                'platform' => 'android',
                'sig_alg' => 'ed25519',
                'ble_ephemeral_seed_encrypted' => $crypto->encryptSeed($crypto->generateDeviceBleSeed()),
                'is_active' => true,
            ]);
        }
        $device->public_key_ed25519 = base64_encode(sodium_crypto_sign_publickey($keyPair));
        $device->save();
        $user->unsetRelation('activeDevice');

        $json = json_encode($body, JSON_THROW_ON_ERROR);
        $signature = sodium_crypto_sign_detached($json, sodium_crypto_sign_secretkey($keyPair));

        return $this->actingAs($user, 'sanctum')->postJson('/api/v1/sync/outbox', $body + [
            'signed_payload' => $json,
            'payload_signature_ed25519' => base64_encode($signature),
        ]);
    }
}
