<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\User;
use App\Models\UserDevice;
use App\Models\UserPasskey;
use App\Services\CryptoEnvelopeService;
use App\Services\PostQuantumAuditService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;

/**
 * Device-bound passkeys for one-tap sign-in.
 *
 * The phone creates a dedicated Ed25519 key pair that it only unlocks after the phone's own
 * biometric / screen-lock check (fingerprint, Face ID). The server stores the PUBLIC key only.
 * Sign-in is a single-use challenge signed by that key — no PIN typed, nothing replayable.
 *
 *   register: POST /auth/passkeys/options (auth) → challenge  →  POST /auth/passkeys (auth) {challenge, public_key, signature}
 *   sign in : POST /auth/passkey/options {credential_id} → challenge  →  POST /auth/passkey/login {credential_id, challenge, signature}
 */
class PasskeyController extends Controller
{
    private const CHALLENGE_TTL_SECONDS = 120;

    public function __construct(
        private readonly CryptoEnvelopeService $crypto,
        private readonly PostQuantumAuditService $audit,
    ) {}

    /** Canonical messages signed by the device (domain-separated so a signature can never be reused elsewhere). */
    public static function registerMessage(int $userId, string $challenge): string
    {
        return 'fajr-passkey-register:v1:'.$userId.':'.$challenge;
    }

    public static function loginMessage(string $credentialId, string $challenge): string
    {
        return 'fajr-passkey-login:v1:'.$credentialId.':'.$challenge;
    }

    public function index(Request $request): JsonResponse
    {
        return response()->json([
            'passkeys' => UserPasskey::query()
                ->where('user_id', $request->user()->id)
                ->latest('id')
                ->get(['id', 'credential_id', 'label', 'device_uid', 'last_used_at', 'created_at']),
        ]);
    }

    public function registrationOptions(Request $request): JsonResponse
    {
        $challenge = bin2hex(random_bytes(32));
        Cache::put($this->cacheKey('reg', $challenge), $request->user()->id, self::CHALLENGE_TTL_SECONDS);

        return response()->json(['challenge' => $challenge, 'expires_in' => self::CHALLENGE_TTL_SECONDS]);
    }

    public function register(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        $validated = $request->validate([
            'challenge' => ['required', 'string', 'size:64'],
            'public_key_ed25519' => ['required', 'string', 'min:40', 'max:64'],
            'signature' => ['required', 'string', 'min:80', 'max:100'],
            'device_uid' => ['nullable', 'string', 'max:128'],
            'label' => ['nullable', 'string', 'max:80'],
        ]);

        $owner = Cache::pull($this->cacheKey('reg', $validated['challenge']));
        if ((int) $owner !== $user->id) {
            return response()->json(['message' => 'انتهت صلاحية طلب إنشاء مفتاح المرور، حاول مرة أخرى.', 'code' => 'CHALLENGE_EXPIRED'], 422);
        }

        if (! $this->verify($validated['public_key_ed25519'], self::registerMessage($user->id, $validated['challenge']), $validated['signature'])) {
            return response()->json(['message' => 'تعذّر التحقق من مفتاح المرور.', 'code' => 'INVALID_SIGNATURE'], 422);
        }

        // One passkey per device: re-registering on the same phone replaces the old key.
        if (! empty($validated['device_uid'])) {
            UserPasskey::query()->where('user_id', $user->id)->where('device_uid', $validated['device_uid'])->delete();
        }

        $passkey = UserPasskey::create([
            'user_id' => $user->id,
            'credential_id' => bin2hex(random_bytes(16)),
            'public_key_ed25519' => $validated['public_key_ed25519'],
            'device_uid' => $validated['device_uid'] ?? null,
            'label' => $validated['label'] ?? 'هذا الهاتف',
        ]);

        $this->audit->record(
            action: 'passkey_registered',
            payload: ['user_id' => $user->id, 'passkey_id' => $passkey->id, 'device_uid' => $passkey->device_uid],
            actorId: $user->id,
            mosqueId: $user->mosque_id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        return response()->json([
            'credential_id' => $passkey->credential_id,
            'label' => $passkey->label,
            'username' => $user->username,
        ], 201);
    }

    public function destroy(Request $request, UserPasskey $passkey): JsonResponse
    {
        abort_unless($passkey->user_id === $request->user()->id, 404);
        $passkey->delete();

        return response()->json(['deleted' => true]);
    }

    /** Public: always answers with a challenge so the endpoint never reveals whether a credential exists. */
    public function loginOptions(Request $request): JsonResponse
    {
        $validated = $request->validate(['credential_id' => ['required', 'string', 'max:64']]);
        $challenge = bin2hex(random_bytes(32));
        Cache::put($this->cacheKey('login', $challenge), $validated['credential_id'], self::CHALLENGE_TTL_SECONDS);

        return response()->json(['challenge' => $challenge, 'expires_in' => self::CHALLENGE_TTL_SECONDS]);
    }

    public function login(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'credential_id' => ['required', 'string', 'max:64'],
            'challenge' => ['required', 'string', 'size:64'],
            'signature' => ['required', 'string', 'min:80', 'max:100'],
            'device_uid' => ['nullable', 'string', 'max:128'],
            'platform' => ['nullable', 'in:android,ios,huawei'],
            'sig_alg' => ['nullable', 'in:ed25519,ed25519+ml-dsa-44'],
            'public_key_ed25519' => ['nullable', 'string'],
        ]);

        $fail = fn () => response()->json(['message' => 'تعذّر الدخول بمفتاح المرور — استخدم رمز PIN.', 'code' => 'PASSKEY_FAILED'], 401);

        // Single use: pulled from cache whether or not the signature is valid.
        $expected = Cache::pull($this->cacheKey('login', $validated['challenge']));
        if ($expected === null || ! hash_equals((string) $expected, $validated['credential_id'])) {
            return $fail();
        }

        $passkey = UserPasskey::query()->where('credential_id', $validated['credential_id'])->with('user')->first();
        $user = $passkey?->user;
        if (! $passkey || ! $user || $user->status !== 'active' || $user->role === User::ROLE_SUPER_ADMIN) {
            return $fail();
        }
        if (! $this->verify($passkey->public_key_ed25519, self::loginMessage($passkey->credential_id, $validated['challenge']), $validated['signature'])) {
            return $fail();
        }

        $passkey->forceFill(['last_used_at' => now()->utc()])->save();

        $bleSeedHex = null;
        if (! empty($validated['device_uid']) && ! empty($validated['public_key_ed25519'])) {
            $bleSeedHex = $this->crypto->generateDeviceBleSeed();
            UserDevice::updateOrCreate(
                ['device_uid' => $validated['device_uid']],
                [
                    'user_id' => $user->id,
                    'platform' => $validated['platform'] ?? 'android',
                    'sig_alg' => $validated['sig_alg'] ?? 'ed25519',
                    'public_key_ed25519' => $validated['public_key_ed25519'],
                    'ble_ephemeral_seed_encrypted' => $this->crypto->encryptSeed($bleSeedHex),
                    'last_synced_at' => now()->utc(),
                    'is_active' => true,
                ]
            );
        }

        $this->audit->record(
            action: 'passkey_login',
            payload: ['user_id' => $user->id, 'passkey_id' => $passkey->id],
            actorId: $user->id,
            mosqueId: $user->mosque_id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        $token = $user->createToken($validated['device_uid'] ?? 'passkey')->plainTextToken;

        return response()->json([
            'token' => $token,
            'server_utc_ms' => now()->utc()->getTimestampMs(),
            'ble_ephemeral_seed' => $bleSeedHex,
            'user' => [
                'id' => $user->id,
                'name' => $user->name,
                'username' => $user->username,
                'short_code' => $user->short_code,
                'role' => $user->role,
                'mosque_id' => $user->mosque_id,
                'age_group' => $user->age_group,
                'trust_score' => $user->effectiveTrustScore(),
                'is_absolute_trusted' => $user->is_absolute_trusted,
            ],
        ]);
    }

    private function verify(string $publicKeyB64, string $message, string $signatureB64): bool
    {
        $pub = base64_decode($publicKeyB64, true);
        $sig = base64_decode($signatureB64, true);
        if ($pub === false || $sig === false || strlen($pub) !== SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES || strlen($sig) !== SODIUM_CRYPTO_SIGN_BYTES) {
            return false;
        }

        try {
            return sodium_crypto_sign_verify_detached($sig, $message, $pub);
        } catch (\Throwable) {
            return false;
        }
    }

    private function cacheKey(string $kind, string $challenge): string
    {
        return 'fajr:passkey:'.$kind.':'.$challenge;
    }
}
