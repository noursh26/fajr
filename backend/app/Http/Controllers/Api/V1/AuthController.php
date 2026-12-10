<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\User;
use App\Models\UserBiometric;
use App\Models\UserDevice;
use App\Services\CryptoEnvelopeService;
use App\Services\PostQuantumAuditService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;

class AuthController extends Controller
{
    public function __construct(
        private readonly CryptoEnvelopeService $crypto,
        private readonly PostQuantumAuditService $audit,
    ) {}

    /**
     * Unified login for Admin Dashboard (email/username + password) OR Mobile Students (username/short_code + PIN).
     */
    public function login(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'identifier' => ['required', 'string', 'max:120'],
            'pin' => ['nullable', 'string', 'min:4', 'max:12'],
            'password' => ['nullable', 'string', 'min:6', 'max:128'],
            'mosque_id' => ['nullable', 'integer', 'exists:mosques,id'],
            'device_uid' => ['nullable', 'string', 'max:128'],
            'platform' => ['nullable', 'in:android,ios,huawei,web'],
            'sig_alg' => ['nullable', 'in:ed25519,ed25519+ml-dsa-44'],
            'public_key_ed25519' => ['nullable', 'string'],
            'public_key_mldsa44' => ['nullable', 'string'],
        ]);

        $identifier = trim($validated['identifier']);

        $user = User::query()
            ->where(function ($q) use ($identifier, $validated) {
                $q->where('email', $identifier)
                    ->orWhere('username', $identifier);
                if (! empty($validated['mosque_id'])) {
                    $q->orWhere(fn ($sq) => $sq->where('mosque_id', $validated['mosque_id'])->where('short_code', $identifier));
                }
            })
            ->first();

        if (! $user || $user->status !== 'active') {
            return response()->json(['message' => 'بيانات الدخول غير صحيحة أو الحساب غير مفعّل.'], 401);
        }

        $passwordValid = ! empty($validated['password']) && $user->password && Hash::check($validated['password'], $user->password);
        $pinValid = ! empty($validated['pin']) && $user->pin_hash && Hash::check($validated['pin'], $user->pin_hash);

        if (! $passwordValid && ! $pinValid) {
            return response()->json(['message' => 'الرمز السري أو كلمة المرور غير صحيحة.'], 401);
        }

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
                    'public_key_mldsa44' => $validated['public_key_mldsa44'] ?? null,
                    'ble_ephemeral_seed_encrypted' => $this->crypto->encryptSeed($bleSeedHex),
                    'last_synced_at' => now()->utc(),
                    'is_active' => true,
                ]
            );
        }

        $token = $user->createToken($validated['device_uid'] ?? 'admin-web')->plainTextToken;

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

    /**
     * Enroll encrypted face embedding centroid (AES-256-GCM) with 1:N Anti-Face-Swap uniqueness check.
     */
    public function enrollBiometric(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();

        $validated = $request->validate([
            'target_user_id' => ['nullable', 'integer', 'exists:users,id'],
            'centroid_vector' => ['required', 'array', 'min:64', 'max:512'],
            'centroid_vector.*' => ['numeric'],
            'model_version' => ['nullable', 'string', 'max:48'],
            'enrolled_samples' => ['nullable', 'integer', 'min:1', 'max:10'],
            'parental_consent' => ['nullable', 'boolean'],
        ]);

        $target = ! empty($validated['target_user_id'])
            ? User::findOrFail($validated['target_user_id'])
            : $actor;

        if ($target->id !== $actor->id && ! in_array($actor->role, [User::ROLE_SUPER_ADMIN, User::ROLE_COORDINATOR], true)) {
            return response()->json(['message' => 'غير مصرح بتسجيل بصمة لمستخدم آخر.'], 403);
        }

        if ($target->age_group === User::AGE_CHILD && empty($validated['parental_consent']) && $target->parental_consent_at === null) {
            return response()->json([
                'message' => 'فئة الأطفال لا تتطلب بصمة وجه سحابية افتراضياً؛ يلزم توثيق موافقة ولي الأمر أو استخدام مسار الشهود.',
            ], 422);
        }

        $vector = array_map('floatval', $validated['centroid_vector']);

        // Anti-Face-Swap Guard #1: 1:N Uniqueness inside the same mosque
        if ($target->mosque_id) {
            $uniqueness = $this->crypto->checkMosqueFaceUniqueness($target->mosque_id, $target->id, $vector);
            if (! $uniqueness['unique']) {
                $this->audit->record(
                    action: 'biometric_duplicate_blocked',
                    payload: [
                        'target_user_id' => $target->id,
                        'conflict_user_id' => $uniqueness['conflict_user_id'],
                        'similarity' => $uniqueness['similarity'],
                    ],
                    actorId: $actor->id,
                    mosqueId: $target->mosque_id,
                    subjectType: 'user',
                    subjectId: $target->id,
                    ipAddress: $request->ip(),
                );

                return response()->json([
                    'message' => 'تم رفض التسجيل: هذا الوجه مسجّل بالفعل لحساب آخر في نفس المسجد.',
                    'code' => 'DUPLICATE_FACE_IN_MOSQUE',
                ], 409);
            }
        }

        if (! empty($validated['parental_consent']) && $target->parental_consent_at === null) {
            $target->parental_consent_at = now()->utc();
            $target->save();
        }

        $biometric = UserBiometric::updateOrCreate(
            ['user_id' => $target->id],
            [
                'encrypted_centroid_aes256gcm' => $this->crypto->encryptVector($vector),
                'vector_dim' => count($vector),
                'model_version' => $validated['model_version'] ?? 'edgeface_xxs_v1',
                'enrolled_samples' => $validated['enrolled_samples'] ?? 3,
                'enrolled_at' => now()->utc(),
                'expires_at' => now()->utc()->addMonths(6),
            ]
        );

        return response()->json([
            'enrolled' => true,
            'user_id' => $target->id,
            'expires_at' => $biometric->expires_at->toIso8601String(),
        ]);
    }

    /**
     * Mandatory Apple/Google Store in-app permanent account & biometric deletion endpoint.
     */
    public function deleteAccount(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();

        $this->audit->record(
            action: 'account_deleted_by_user',
            payload: ['user_id' => $user->id, 'mosque_id' => $user->mosque_id],
            actorId: $user->id,
            mosqueId: $user->mosque_id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        $user->biometric()?->delete();
        $user->devices()->delete();
        $user->tokens()->delete();
        $user->update([
            'name' => 'حساب محذوف #'.$user->id,
            'username' => null,
            'email' => null,
            'guardian_phone' => null,
            'pin_hash' => null,
            'status' => 'suspended',
        ]);

        return response()->json(['deleted' => true, 'message' => 'تم حذف الحساب وكافة البيانات البيومترية نهائياً.']);
    }
}
