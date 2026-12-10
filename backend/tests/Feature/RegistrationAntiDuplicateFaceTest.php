<?php

namespace Tests\Feature;

use App\Models\AuditChainEntry;
use App\Models\Mosque;
use App\Models\User;
use App\Models\UserBiometric;
use App\Services\PostQuantumAuditService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class RegistrationAntiDuplicateFaceTest extends TestCase
{
    use RefreshDatabase;

    /**
     * @return list<float>
     */
    private function makeDeterministicFaceVector(int $seed, float $noise = 0.0): array
    {
        $vec = [];
        $normSq = 0.0;
        for ($i = 0; $i < 192; $i++) {
            $val = sin(($i + 1) * ($seed * 1.37)) + cos(($i + 3) * ($seed * 0.71));
            if ($noise > 0.0) {
                $val += $noise * sin(($i + 7) * 3.13);
            }
            $vec[] = $val;
            $normSq += $val * $val;
        }
        $norm = sqrt($normSq);

        return array_map(fn (float $v) => round($v / $norm, 6), $vec);
    }

    public function test_adult_and_minor_registration_with_guardian_face_unique_id_and_face_login(): void
    {
        $mosqueA = Mosque::create([
            'name' => 'مسجد النور',
            'city' => 'عمّان',
            'country' => 'JO',
            'latitude' => 31.9539,
            'longitude' => 35.9106,
            'status' => 'active',
        ]);
        $mosqueB = Mosque::create([
            'name' => 'مسجد الهداية',
            'city' => 'إربد',
            'country' => 'JO',
            'latitude' => 32.5568,
            'longitude' => 35.8469,
            'status' => 'active',
        ]);

        // Public mosque list works without auth
        $this->getJson('/api/v1/auth/mosques')
            ->assertOk()
            ->assertJsonCount(2, 'mosques');

        $kp1 = sodium_crypto_sign_keypair();
        $pub1 = base64_encode(sodium_crypto_sign_publickey($kp1));
        $kp2 = sodium_crypto_sign_keypair();
        $pub2 = base64_encode(sodium_crypto_sign_publickey($kp2));

        $adultFace = $this->makeDeterministicFaceVector(11);
        $guardianFace = $this->makeDeterministicFaceVector(55);
        $minor1Face = $this->makeDeterministicFaceVector(29);
        $minor2Face = $this->makeDeterministicFaceVector(43);

        // 1. Adult registration with unique live face -> 201 Created, encrypted vector + unique biometric_uid stored
        $resAdult = $this->postJson('/api/v1/auth/register', [
            'name' => 'أحمد البالغ',
            'username' => 'ahmad_adult',
            'pin' => '4829',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'adult',
            'device_uid' => 'device-adult-001',
            'platform' => 'android',
            'public_key_ed25519' => $pub1,
            'face_embedding' => $adultFace,
            'liveness_score' => 0.94,
            'biometric_consent' => true,
        ]);

        $resAdult->assertCreated()
            ->assertJsonPath('user.username', 'ahmad_adult')
            ->assertJsonPath('user.trust_score', 0.1)
            ->assertJsonPath('guardian_verified', false)
            ->assertJsonStructure(['token', 'ble_ephemeral_seed', 'biometric_uid', 'user']);

        $adultBiometricUid = $resAdult->json('biometric_uid');
        $this->assertNotEmpty($adultBiometricUid);

        // 2. Duplicate adult face attempt (different username, device, mosque) -> 409 BLOCKED!
        $this->postJson('/api/v1/auth/register', [
            'name' => 'حساب مكرر وهمي',
            'username' => 'fake_duplicate_99',
            'pin' => '1122',
            'mosque_id' => $mosqueB->id,
            'age_group' => 'adult',
            'device_uid' => 'device-unique-002',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $this->makeDeterministicFaceVector(11, 0.08),
            'liveness_score' => 0.91,
            'biometric_consent' => true,
        ])->assertStatus(409)
            ->assertJsonPath('code', 'DUPLICATE_FACE_REGISTERED');

        $this->assertDatabaseMissing('users', ['username' => 'fake_duplicate_99']);
        $this->assertDatabaseHas('audit_chain', ['action' => 'duplicate_face_registration_blocked']);

        // 3. Minor WITHOUT guardian live face -> 422 REJECTED!
        $this->postJson('/api/v1/auth/register', [
            'name' => 'عمر القاصر',
            'username' => 'omar_minor_no_guardian',
            'pin' => '5566',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'high',
            'device_uid' => 'device-minor-001',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $minor1Face,
            'liveness_score' => 0.92,
            'biometric_consent' => true,
        ])->assertStatus(422)
            ->assertJsonValidationErrors(['guardian_name', 'guardian_face_embedding', 'guardian_liveness_score']);

        // 4. Minor scanning THEIR OWN face as guardian -> 422 GUARDIAN_FACE_SAME_AS_STUDENT!
        $this->postJson('/api/v1/auth/register', [
            'name' => 'عمر القاصر',
            'username' => 'omar_self_guardian',
            'pin' => '5566',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'middle',
            'guardian_name' => 'ولي أمر وهمي',
            'device_uid' => 'device-minor-001',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $minor1Face,
            'liveness_score' => 0.92,
            'guardian_face_embedding' => $this->makeDeterministicFaceVector(29, 0.05),
            'guardian_liveness_score' => 0.90,
            'biometric_consent' => true,
        ])->assertStatus(422)
            ->assertJsonPath('code', 'GUARDIAN_FACE_SAME_AS_STUDENT');

        // 5. Minor WITH valid live Guardian face -> 201 Created, stores encrypted student + guardian centroids & unique biometric_uid!
        $resMinor1 = $this->postJson('/api/v1/auth/register', [
            'name' => 'عمر بن سعيد',
            'username' => 'omar_minor',
            'pin' => '5566',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'middle',
            'guardian_name' => 'سعيد الوالد',
            'guardian_phone' => '0790001122',
            'device_uid' => 'device-minor-001',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $minor1Face,
            'liveness_score' => 0.92,
            'guardian_face_embedding' => $guardianFace,
            'guardian_liveness_score' => 0.95,
            'biometric_consent' => true,
        ]);

        $resMinor1->assertCreated()
            ->assertJsonPath('guardian_verified', true)
            ->assertJsonPath('user.age_group', 'middle');

        $minor1Bio = UserBiometric::where('user_id', $resMinor1->json('user.id'))->firstOrFail();
        $this->assertNotEmpty($minor1Bio->biometric_uid);
        $this->assertEquals('سعيد الوالد', $minor1Bio->guardian_name);
        $this->assertNotEmpty($minor1Bio->guardian_encrypted_centroid_aes256gcm);
        $this->assertNotNull($minor1Bio->guardian_verified_at);

        // 6. Another minor trying to use Omar (an existing minor!) as their guardian -> 409 GUARDIAN_CANNOT_BE_MINOR!
        $this->postJson('/api/v1/auth/register', [
            'name' => 'زيد الصديق',
            'username' => 'zaid_friend_guardian',
            'pin' => '3344',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'child',
            'guardian_name' => 'عمر الصديق',
            'device_uid' => 'device-minor-002',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $minor2Face,
            'liveness_score' => 0.91,
            'guardian_face_embedding' => $this->makeDeterministicFaceVector(29, 0.04),
            'guardian_liveness_score' => 0.89,
            'biometric_consent' => true,
        ])->assertStatus(409)
            ->assertJsonPath('code', 'GUARDIAN_CANNOT_BE_MINOR');

        // 7. Same parent (سعيد الوالد) registers a second sibling (different child face, same parent face) -> 201 Created!
        $this->postJson('/api/v1/auth/register', [
            'name' => 'يوسف بن سعيد',
            'username' => 'yousef_sibling',
            'pin' => '7788',
            'mosque_id' => $mosqueA->id,
            'age_group' => 'child',
            'guardian_name' => 'سعيد الوالد',
            'device_uid' => 'device-minor-003',
            'platform' => 'android',
            'public_key_ed25519' => $pub2,
            'face_embedding' => $minor2Face,
            'liveness_score' => 0.89,
            'guardian_face_embedding' => $this->makeDeterministicFaceVector(55, 0.05),
            'guardian_liveness_score' => 0.93,
            'biometric_consent' => true,
        ])->assertCreated()
            ->assertJsonPath('guardian_verified', true);

        // 8. Face as Unique Identifier: Login using ONLY live face + PIN (no username/code!) -> 200 OK matching exact account!
        $faceLoginRes = $this->postJson('/api/v1/auth/face-login', [
            'face_embedding' => $this->makeDeterministicFaceVector(11, 0.06),
            'liveness_score' => 0.93,
            'pin' => '4829',
            'device_uid' => 'device-adult-001',
            'platform' => 'android',
            'public_key_ed25519' => $pub1,
        ]);

        $faceLoginRes->assertOk()
            ->assertJsonPath('user.username', 'ahmad_adult')
            ->assertJsonPath('biometric_uid', $adultBiometricUid);

        // Authenticated 1:N face identification returns the unique user matching the live face
        $this->withToken($faceLoginRes->json('token'))
            ->postJson('/api/v1/auth/identify-face', [
                'face_embedding' => $this->makeDeterministicFaceVector(29, 0.04),
                'liveness_score' => 0.91,
            ])
            ->assertOk()
            ->assertJsonPath('matched', true)
            ->assertJsonPath('user.name', 'عمر بن سعيد')
            ->assertJsonPath('biometric_uid', $minor1Bio->biometric_uid);

        // Verify ML-DSA-65 + SHA3-256 audit chain integrity across all events
        $chain = app(PostQuantumAuditService::class)->verifyChain();
        $this->assertTrue($chain['valid']);
        $this->assertGreaterThanOrEqual(4, AuditChainEntry::count());
        $this->assertEquals(3, User::count());
    }

    public function test_stealth_admin_gate_hides_admin_routes_with_404_when_key_is_missing(): void
    {
        config()->set('fajr.admin_gate_key', 'super-secret-gate-key-12345');

        $admin = User::create([
            'name' => 'سوبر أدمن',
            'email' => 'secret@fajr.local',
            'username' => 'secret_admin',
            'role' => User::ROLE_SUPER_ADMIN,
            'password' => Hash::make('StrongPass#2026'),
            'age_group' => User::AGE_ADULT,
            'trust_score' => 1.0,
            'is_absolute_trusted' => true,
            'status' => 'active',
        ]);

        // 0. Unauthenticated probe to /api/v1/admin/overview WITHOUT gate header -> silent 404 (not 401!)
        $this->getJson('/api/v1/admin/overview')->assertNotFound();

        // 1. Attempting Super Admin login WITHOUT the secret gate header -> silently rejected (401)
        $this->postJson('/api/v1/auth/login', [
            'identifier' => 'secret@fajr.local',
            'password' => 'StrongPass#2026',
            'platform' => 'web',
        ])->assertStatus(401);

        // 2. Super Admin login WITH the secret gate header -> 200 OK
        $loginRes = $this->withHeader('X-Fajr-Admin-Gate', 'super-secret-gate-key-12345')
            ->postJson('/api/v1/auth/login', [
                'identifier' => 'secret@fajr.local',
                'password' => 'StrongPass#2026',
                'platform' => 'web',
            ])
            ->assertOk();

        $token = $loginRes->json('token');

        // 3. Probing /api/v1/admin/overview WITHOUT the gate header (even with a valid token!) -> 404 Not Found!
        $this->flushHeaders()
            ->withToken($token)
            ->getJson('/api/v1/admin/overview')
            ->assertNotFound();

        // 4. Accessing /api/v1/admin/overview WITH valid gate header + token -> 200 OK!
        $this->withToken($token)
            ->withHeader('X-Fajr-Admin-Gate', 'super-secret-gate-key-12345')
            ->getJson('/api/v1/admin/overview')
            ->assertOk()
            ->assertJsonStructure(['metrics', 'pqc_audit_integrity']);
    }
}
