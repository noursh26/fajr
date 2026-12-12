<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Mosque;
use App\Models\StreakFreeze;
use App\Models\User;
use App\Models\UserDevice;
use App\Services\CryptoEnvelopeService;
use App\Services\PrayerTimeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use ParagonIE\PQCrypto\MLDSA44;
use Tests\TestCase;

class HybridPostQuantumAndAdminTest extends TestCase
{
    use RefreshDatabase;

    public function test_hybrid_ed25519_plus_mldsa44_outbox_signature_accepts_valid_and_rejects_tampered(): void
    {
        $campaign = Campaign::create([
            'name' => 'حملة كمّية',
            'slug' => 'pqc-campaign',
            'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(20)->toDateString(),
            'status' => 'active',
        ]);
        $mosque = Mosque::create([
            'name' => 'مسجد PQC',
            'city' => 'عمّان',
            'latitude' => 31.9539,
            'longitude' => 35.9106,
            'timezone' => 'Asia/Amman',
            'calc_method' => 'JORDAN',
        ]);
        $student = User::create([
            'name' => 'طالب كمّي',
            'role' => User::ROLE_STUDENT,
            'mosque_id' => $mosque->id,
            'pin_hash' => Hash::make('1234'),
            'status' => 'active',
        ]);

        // Generate real Ed25519 + NIST FIPS 204 ML-DSA-44 hybrid keypairs!
        $edKp = sodium_crypto_sign_keypair();
        $edSk = sodium_crypto_sign_secretkey($edKp);
        $edPk = sodium_crypto_sign_publickey($edKp);

        $mldsa44 = new MLDSA44;
        $pqKeys = $mldsa44->keyGen();
        $pqSk = $pqKeys['signingKey'];
        $pqVk = $pqKeys['verificationKey'];

        $crypto = app(CryptoEnvelopeService::class);
        UserDevice::create([
            'user_id' => $student->id,
            'device_uid' => 'pqc-hybrid-dev-1',
            'platform' => 'android',
            'sig_alg' => 'ed25519+ml-dsa-44',
            'public_key_ed25519' => base64_encode($edPk),
            'public_key_mldsa44' => base64_encode($pqVk->bytes()),
            'ble_ephemeral_seed_encrypted' => $crypto->encryptSeed($crypto->generateDeviceBleSeed()),
            'is_active' => true,
        ]);

        $today = now($mosque->timezone)->toDateString();
        $validTs = app(PrayerTimeService::class)->getFajrWindowForDate($mosque, $today, 30)['adhan_utc']->addMinutes(5);
        // Exactly like the app: the signed canonical string IS the queued JSON body.
        $body = [
            'device_uid' => 'pqc-hybrid-dev-1',
            'self_checkin' => [
                'gps_lat' => 31.9540,
                'gps_lng' => 35.9107,
                'gps_utc_ms' => $validTs->getTimestampMs(),
                'monotonic_utc_ms' => $validTs->getTimestampMs(),
                'self_face_liveness_score' => 0.96,
            ],
        ];
        $canonical = json_encode($body);

        $edSigB64 = base64_encode(sodium_crypto_sign_detached($canonical, $edSk));
        $pqSigB64 = base64_encode($pqSk->sign($canonical, 'fajr-outbox-v1')->bytes());

        $payload = array_merge($body, [
            'sig_alg' => 'ed25519+ml-dsa-44',
            'payload_signature_ed25519' => $edSigB64,
            'payload_signature_mldsa44' => $pqSigB64,
        ]);

        // 1. Valid hybrid Ed25519 + ML-DSA-44 signature succeeds (200 OK)
        $this->actingAs($student, 'sanctum')
            ->withHeader('X-Signed-Payload', $canonical)
            ->postJson('/api/v1/sync/outbox', $payload)
            ->assertOk();

        // 1b. A valid signature over one payload must not vouch for a different body.
        $swapped = $payload;
        $swapped['self_checkin']['gps_lat'] = 31.9999;
        $this->actingAs($student, 'sanctum')
            ->withHeader('X-Signed-Payload', $canonical)
            ->postJson('/api/v1/sync/outbox', $swapped)
            ->assertStatus(401)
            ->assertJsonPath('code', 'SIGNED_PAYLOAD_MISMATCH');

        // 2. Tampered ML-DSA-44 signature (even with valid Ed25519!) MUST be rejected (401)!
        $tamperedBytes = base64_decode($pqSigB64);
        $tamperedBytes[0] = chr(ord($tamperedBytes[0]) ^ 0xFF);
        $payload['payload_signature_mldsa44'] = base64_encode($tamperedBytes);

        $this->actingAs($student, 'sanctum')
            ->withHeader('X-Signed-Payload', $canonical)
            ->postJson('/api/v1/sync/outbox', $payload)
            ->assertStatus(401);
    }

    public function test_admin_can_update_campaign_mosque_decide_freeze_and_export_csv(): void
    {
        $campaign = Campaign::create([
            'name' => 'حملة أولية',
            'slug' => 'admin-ops-test',
            'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(20)->toDateString(),
            'points_base' => 10,
            'checkin_window_minutes' => 30,
            'status' => 'active',
        ]);
        $mosque = Mosque::create([
            'name' => 'مسجد البداية',
            'city' => 'عمّان',
            'latitude' => 31.95,
            'longitude' => 35.91,
            'iqamah_offset_min' => 20,
        ]);
        $admin = User::create([
            'name' => 'المدير',
            'role' => User::ROLE_SUPER_ADMIN,
            'mosque_id' => $mosque->id,
            'is_absolute_trusted' => true,
            'trust_score' => 1.0,
        ]);
        $student = User::create([
            'name' => 'طالب معذور',
            'role' => User::ROLE_STUDENT,
            'mosque_id' => $mosque->id,
        ]);

        // Update campaign
        $this->actingAs($admin, 'sanctum')
            ->patchJson("/api/v1/admin/campaigns/{$campaign->id}", ['points_early' => 7])
            ->assertOk()
            ->assertJsonPath('campaign.points_early', 7);

        // Update mosque offset
        $this->actingAs($admin, 'sanctum')
            ->patchJson("/api/v1/admin/mosques/{$mosque->id}", ['iqamah_offset_min' => 25, 'adhan_offset_min' => 1])
            ->assertOk()
            ->assertJsonPath('mosque.iqamah_offset_min', 25);

        // Student requests freeze -> Admin approves
        $freezeRes = $this->actingAs($student, 'sanctum')
            ->postJson('/api/v1/streaks/freeze-request', [
                'fajr_date' => now()->toDateString(),
                'reason' => 'سفر مع العائلة',
            ])
            ->assertCreated();

        $freezeId = $freezeRes->json('freeze.id');
        $this->actingAs($admin, 'sanctum')
            ->postJson("/api/v1/admin/streak-freezes/{$freezeId}/decide", ['decision' => 'approved'])
            ->assertOk()
            ->assertJsonPath('freeze.status', 'approved');

        $this->assertEquals('approved', StreakFreeze::find($freezeId)->status);

        // Export UTF-8 Arabic CSV
        $csvRes = $this->actingAs($admin, 'sanctum')
            ->get('/api/v1/admin/export/attendance.csv')
            ->assertOk();

        $this->assertStringContainsString('text/csv', (string) $csvRes->headers->get('Content-Type'));
    }
}
