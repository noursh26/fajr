<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\BleSighting;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\PointAdjustment;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\User;
use App\Models\UserBiometric;
use App\Models\UserDevice;
use App\Models\UserPasskey;
use App\Services\AdminSecondFactor;
use App\Services\CryptoEnvelopeService;
use App\Services\DeviceIdentity;
use App\Services\PostQuantumAuditService;
use App\Support\LoginThrottle;
use App\Support\UsernameGenerator;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
use Laravel\Sanctum\PersonalAccessToken;

class AuthController extends Controller
{
    public function logout(Request $request): JsonResponse
    {
        $token = $request->user()->currentAccessToken();
        if ($token instanceof PersonalAccessToken) {
            $token->delete();
        }

        return response()->json(['logged_out' => true]);
    }

    public function __construct(
        private readonly CryptoEnvelopeService $crypto,
        private readonly PostQuantumAuditService $audit,
        private readonly UsernameGenerator $usernames,
    ) {}

    /**
     * Suggest a unique username from the student's name (registration never asks them to invent one).
     */
    public function usernameSuggestion(Request $request): JsonResponse
    {
        $validated = $request->validate(['name' => ['required', 'string', 'min:2', 'max:120']]);

        return response()->json(['username' => $this->usernames->suggest($validated['name'])]);
    }

    /**
     * Public minimal list of active mosques for self-registration picker inside the mobile app.
     */
    public function publicMosques(): JsonResponse
    {
        $mosques = Mosque::query()
            ->where('status', 'active')
            ->orderBy('name')
            ->get(['id', 'name', 'city']);

        return response()->json(['mosques' => $mosques]);
    }

    /**
     * Self-Registration inside the Mobile App with:
     * 1. Mandatory live face liveness & AES-256-GCM encrypted centroid stored on EVERY account
     *    with a globally unique `biometric_uid` so the face acts as a unique identifier.
     * 2. System-wide 1:N Anti-Duplicate-Face guard across ALL mosques & active accounts.
     * 3. Mandatory Parent/Guardian live face verification for ALL minors (`child`, `middle`, `high`)
     *    to prevent unauthorized / random minor account creation.
     */
    public function register(Request $request): JsonResponse
    {
        $needsGuardianFace = $request->input('age_group') === User::AGE_CHILD;
        $isMinor = $request->input('age_group') !== User::AGE_ADULT;

        $rules = [
            'name' => ['required', 'string', 'min:3', 'max:120'],
            // Optional: generated automatically from the name when the student does not pick one.
            'username' => ['nullable', 'string', 'min:3', 'max:40', 'regex:/^[a-z0-9._]+$/i', 'unique:users,username'],
            'pin' => ['required', 'digits_between:4,6'],
            'mosque_id' => ['required', 'integer', 'exists:mosques,id'],
            'age_group' => ['required', 'in:child,middle,high,adult'],
            'guardian_consent' => [$isMinor ? 'required' : 'sometimes', 'accepted'],
            'guardian_name' => [$isMinor ? 'required' : 'nullable', 'string', 'min:3', 'max:120'],
            'guardian_phone' => ['nullable', 'string', 'max:32'],
            'device_uid' => ['required', 'string', 'min:6', 'max:128'],
            'platform' => ['nullable', 'in:android,ios,huawei'],
            'sig_alg' => ['nullable', 'in:ed25519,ed25519+ml-dsa-44'],
            'public_key_ed25519' => ['required', 'string', 'min:32'],
            'public_key_mldsa44' => ['nullable', 'string'],
            'face_embedding' => ['required', 'array', 'min:64', 'max:512'],
            'face_embedding.*' => ['numeric'],
            'liveness_score' => ['required', 'numeric', 'min:0.70', 'max:1.0'],
            'biometric_consent' => ['required', 'accepted'],
            'model_version' => ['nullable', 'in:sface_2021dec_int8_flip,mlkit_geometry_v1,edgeface_xxs_v1,edgeface_xxs_192'],
            // Mandatory Guardian Live Face for Minors (< 18)
            'guardian_face_embedding' => [$needsGuardianFace ? 'required' : 'prohibited', 'array', 'min:64', 'max:512'],
            'guardian_face_embedding.*' => ['numeric'],
            'guardian_liveness_score' => [$needsGuardianFace ? 'required' : 'prohibited', 'numeric', 'min:0.70', 'max:1.0'],
        ];

        $validated = $request->validate($rules, [
            'username.unique' => 'اسم المستخدم مستخدم مسبقاً، اختر اسماً آخر.',
            'username.regex' => 'اسم المستخدم يتكون من أحرف إنجليزية وأرقام ونقطة فقط.',
            'liveness_score.min' => 'فشل التحقق من حيوية الوجه — يرجى التصوير المباشر بوجه حقيقي.',
            'biometric_consent.accepted' => 'يلزم الموافقة على حفظ البصمة الرياضية المشفّرة للوجه كمعرّف فريد للحساب.',
            'guardian_name.required' => 'يلزم إدخال اسم ولي الأمر لتوثيق حساب القاصر.',
            'guardian_face_embedding.required' => 'يلزم التحقق من وجه ولي الأمر عند عمر 10 سنوات أو أقل.',
            'guardian_liveness_score.required' => 'يلزم اجتياز فحص حيوية وجه ولي الأمر أمام الكاميرا.',
            'guardian_liveness_score.min' => 'فشل فحص حيوية وجه ولي الأمر — يرجى تصوير ولي الأمر مباشرةً أمام الكاميرا.',
        ]);

        $validated['username'] = filled($validated['username'] ?? null)
            ? strtolower(trim($validated['username']))
            : $this->usernames->suggest($validated['name']);

        $mosque = Mosque::query()
            ->where('id', $validated['mosque_id'])
            ->where('status', 'active')
            ->first();

        if (! $mosque) {
            return response()->json(['message' => 'المسجد المختار غير متاح حالياً.'], 422);
        }

        $vector = array_map('floatval', $validated['face_embedding']);
        if (count($vector) !== (($validated['model_version'] ?? '') === 'sface_2021dec_int8_flip' ? 128 : 192) || ! $this->crypto->isValidFaceVector($vector)) {
            return response()->json([
                'message' => 'بيانات بصمة الوجه غير صالحة، يرجى إعادة المحاولة في إضاءة واضحة.',
                'code' => 'INVALID_FACE_EMBEDDING',
            ], 422);
        }

        $guardianVector = null;
        $guardianValidation = null;
        if ($needsGuardianFace) {
            $guardianVector = array_map('floatval', $validated['guardian_face_embedding']);
            abort_unless(count($guardianVector) === count($vector), 422);
            $guardianValidation = $this->crypto->validateGuardianFaceForMinor($vector, $guardianVector, $validated['model_version'] ?? null);

            if (! $guardianValidation['valid']) {
                $status = match ($guardianValidation['code']) {
                    'GUARDIAN_CANNOT_BE_MINOR' => 409,
                    'GUARDIAN_MINOR_LIMIT_REACHED' => 429,
                    default => 422,
                };

                $this->audit->record(
                    action: 'minor_guardian_verification_rejected',
                    payload: [
                        'attempted_username' => strtolower(trim($validated['username'])),
                        'mosque_id' => $mosque->id,
                        'age_group' => $validated['age_group'],
                        'reason_code' => $guardianValidation['code'],
                    ],
                    actorId: null,
                    mosqueId: $mosque->id,
                    subjectType: 'registration',
                    subjectId: null,
                    ipAddress: $request->ip(),
                );

                return response()->json([
                    'message' => $guardianValidation['message'],
                    'code' => $guardianValidation['code'],
                ], $status);
            }
        }

        // Prevent one physical device from creating multiple sockpuppet accounts
        $existingDevice = UserDevice::query()
            ->where('device_uid', $validated['device_uid'])
            ->where('is_active', true)
            ->whereHas('user', fn ($q) => $q->where('status', 'active'))
            ->first();

        if ($existingDevice) {
            return response()->json([
                'message' => 'هذا الجهاز مرتبط مسبقاً بحساب نشط — يرجى تسجيل الدخول بدلاً من إنشاء حساب جديد.',
                'code' => 'DEVICE_ALREADY_REGISTERED',
            ], 409);
        }

        // Global 1:N Anti-Duplicate-Face Check across ALL mosques & active users
        $uniqueness = $this->crypto->checkGlobalFaceUniqueness($vector, null, $validated['model_version'] ?? null);
        if (! $uniqueness['unique']) {
            $this->audit->record(
                action: 'duplicate_face_registration_blocked',
                payload: [
                    'attempted_username' => strtolower(trim($validated['username'])),
                    'attempted_mosque_id' => $mosque->id,
                    'conflict_user_id' => $uniqueness['conflict_user_id'],
                    'conflict_mosque_id' => $uniqueness['conflict_mosque_id'],
                    'similarity' => $uniqueness['similarity'],
                ],
                actorId: null,
                mosqueId: $mosque->id,
                subjectType: 'registration',
                subjectId: $uniqueness['conflict_user_id'],
                ipAddress: $request->ip(),
            );

            return response()->json([
                'message' => 'تم رفض إنشاء الحساب: هذا الوجه مسجّل بالفعل لحساب آخر في النظام — لا يُسمح بتكرار الحسابات لنفس الشخص.',
                'code' => 'DUPLICATE_FACE_REGISTERED',
            ], 409);
        }

        $bleSeedHex = $this->crypto->generateDeviceBleSeed();
        $biometricUid = (string) Str::uuid();

        /** @var User $user */
        $user = DB::transaction(function () use (
            $validated,
            $mosque,
            $vector,
            $guardianVector,
            $isMinor,
            $bleSeedHex,
            $biometricUid,
        ) {
            $shortCode = $this->generateUniqueShortCode($mosque->id);

            $created = User::create([
                'name' => trim($validated['name']),
                'username' => strtolower(trim($validated['username'])),
                'short_code' => $shortCode,
                'role' => User::ROLE_STUDENT,
                'mosque_id' => $mosque->id,
                'pin_hash' => Hash::make($validated['pin']),
                'age_group' => $validated['age_group'],
                'has_phone' => true,
                'trust_score' => 0.1000, // Strict Zero-Trust initial score
                'is_absolute_trusted' => false,
                'guardian_phone' => $validated['guardian_phone'] ?? null,
                'parental_consent_at' => $isMinor ? now()->utc() : null,
                'status' => 'active',
            ]);

            UserBiometric::create([
                'user_id' => $created->id,
                'biometric_uid' => $biometricUid,
                'encrypted_centroid_aes256gcm' => $this->crypto->encryptVector($vector),
                'vector_dim' => count($vector),
                'model_version' => $validated['model_version'] ?? 'edgeface_xxs_v1',
                'enrolled_samples' => 1,
                'guardian_name' => $isMinor ? trim((string) $validated['guardian_name']) : null,
                'guardian_encrypted_centroid_aes256gcm' => ($isMinor && $guardianVector !== null)
                    ? $this->crypto->encryptVector($guardianVector)
                    : null,
                'guardian_liveness_score' => $guardianVector !== null ? (float) $validated['guardian_liveness_score'] : null,
                'guardian_verified_at' => $guardianVector !== null ? now()->utc() : null,
                'enrolled_at' => now()->utc(),
                'expires_at' => now()->utc()->addYear(),
            ]);

            app(DeviceIdentity::class)->bind($created, $validated, $bleSeedHex);

            return $created;
        });

        $this->audit->record(
            action: $needsGuardianFace ? 'minor_registered_with_guardian_face' : 'user_self_registered_unique_face',
            payload: [
                'user_id' => $user->id,
                'biometric_uid' => $biometricUid,
                'username' => $user->username,
                'mosque_id' => $mosque->id,
                'age_group' => $user->age_group,
                'liveness_score' => (float) $validated['liveness_score'],
                'guardian_verified' => $needsGuardianFace,
                'guardian_adult_user_id' => $guardianValidation['matched_adult_user_id'] ?? null,
            ],
            actorId: $user->id,
            mosqueId: $mosque->id,
            subjectType: 'user',
            subjectId: $user->id,
            ipAddress: $request->ip(),
        );

        $token = $user->createToken($validated['device_uid'], ['*'], now()->addDays(90))->plainTextToken;

        return response()->json([
            'token' => $token,
            'server_utc_ms' => now()->utc()->getTimestampMs(),
            'ble_ephemeral_seed' => $bleSeedHex,
            'mosque_name' => $mosque->name,
            'biometric_uid' => $biometricUid,
            'guardian_verified' => $needsGuardianFace,
            'user' => [
                'id' => $user->id,
                'name' => $user->name,
                'username' => $user->username,
                'short_code' => $user->short_code,
                'role' => $user->role,
                'mosque_id' => $user->mosque_id,
                'age_group' => $user->age_group,
                'trust_score' => $user->effectiveTrustScore(),
                'is_absolute_trusted' => false,
                'biometric_uid' => $biometricUid,
            ],
        ], 201);
    }

    /**
     * Face-as-Unique-Identifier Login:
     * Authenticates any registered mobile user using ONLY their live face (globally unique 1:N lookup)
     * plus their secret PIN (2FA ownership confirmation) — no username or short code required!
     */
    public function faceLogin(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'face_embedding' => ['required', 'array', 'min:64', 'max:512'],
            'face_embedding.*' => ['numeric'],
            'liveness_score' => ['required', 'numeric', 'min:0.70', 'max:1.0'],
            'pin' => ['required', 'digits_between:4,6'],
            'device_uid' => ['required', 'string', 'min:6', 'max:128'],
            'platform' => ['nullable', 'in:android,ios,huawei'],
            'sig_alg' => ['nullable', 'in:ed25519,ed25519+ml-dsa-44'],
            'public_key_ed25519' => ['required', 'string', 'min:32'],
            'public_key_mldsa44' => ['nullable', 'string'],
            'model_version' => ['nullable', 'in:sface_2021dec_int8_flip,mlkit_geometry_v1,edgeface_xxs_v1,edgeface_xxs_192'],
        ]);

        $probe = array_map('floatval', $validated['face_embedding']);
        if (! $this->crypto->isValidFaceVector($probe)) {
            return response()->json(['message' => 'بيانات بصمة الوجه غير صالحة.'], 422);
        }

        $lookup = $this->crypto->identifyUserByFace($probe, null, null, $validated['model_version'] ?? null);
        if (! $lookup['matched'] || $lookup['user'] === null) {
            return response()->json([
                'message' => 'لم يتم العثور على حساب مطابق لهذا الوجه — يمكنك إنشاء حساب جديد.',
                'code' => 'FACE_NOT_FOUND',
            ], 404);
        }

        /** @var User $user */
        $user = $lookup['user'];
        if ($user->status !== 'active' || $user->role === User::ROLE_SUPER_ADMIN) {
            return response()->json([
                'message' => 'لم يتم العثور على حساب مطابق لهذا الوجه — يمكنك إنشاء حساب جديد.',
                'code' => 'FACE_NOT_FOUND',
            ], 404);
        }
        if (LoginThrottle::isLocked($user->id)) {
            return response()->json(LoginThrottle::lockedPayload($user->id), 429);
        }
        if (! $user->pin_hash || ! Hash::check($validated['pin'], $user->pin_hash)) {
            LoginThrottle::fail($user->id);

            return response()->json([
                'message' => 'تم التعرّف على الوجه، لكن رمز الـ PIN غير صحيح.',
                'code' => 'INVALID_PIN',
            ], 401);
        }
        LoginThrottle::clear($user->id);

        $bleSeedHex = $this->crypto->generateDeviceBleSeed();
        $bleSeedHex = app(DeviceIdentity::class)->bind($user, $validated, $bleSeedHex);

        $token = $user->createToken($validated['device_uid'], ['*'], now()->addDays(90))->plainTextToken;

        return response()->json([
            'token' => $token,
            'server_utc_ms' => now()->utc()->getTimestampMs(),
            'ble_ephemeral_seed' => $bleSeedHex,
            'biometric_uid' => $lookup['biometric_uid'],
            'similarity' => $lookup['similarity'],
            'user' => [
                'id' => $user->id,
                'name' => $user->name,
                'username' => $user->username,
                'short_code' => $user->short_code,
                'role' => $user->role,
                'mosque_id' => $user->mosque_id,
                'age_group' => $user->age_group,
                'trust_score' => $user->effectiveTrustScore(),
                'is_absolute_trusted' => $user->hasAbsoluteTrust(),
                'biometric_uid' => $lookup['biometric_uid'],
            ],
        ]);
    }

    /**
     * Authenticated 1:N Face Identity Lookup (for Supervisors & Verified Peers verifying a student by face).
     */
    public function identifyFace(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();
        // Naming a person from a photo (and returning their sign-in code) is for supervisors
        // only: a member could otherwise point the camera at anyone and learn who they are.
        abort_unless(in_array($actor->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true), 403, 'هذه الميزة للمشرفين فقط.');

        $validated = $request->validate([
            'face_embedding' => ['required', 'array', 'min:64', 'max:512'],
            'face_embedding.*' => ['numeric'],
            'liveness_score' => ['required', 'numeric', 'min:0.70', 'max:1.0'],
            'model_version' => ['nullable', 'in:sface_2021dec_int8_flip,mlkit_geometry_v1,edgeface_xxs_v1,edgeface_xxs_192'],
        ]);

        $probe = array_map('floatval', $validated['face_embedding']);
        if (! $this->crypto->isValidFaceVector($probe)) {
            return response()->json(['message' => 'بيانات بصمة الوجه غير صالحة.'], 422);
        }

        // Scope to actor's mosque unless Super Admin
        $mosqueScope = $actor->role === User::ROLE_SUPER_ADMIN ? null : $actor->mosque_id;
        abort_if($actor->role !== User::ROLE_SUPER_ADMIN && ! $mosqueScope, 403);
        $lookup = $this->crypto->identifyUserByFace($probe, null, $mosqueScope, $validated['model_version'] ?? null);

        if (! $lookup['matched'] || $lookup['user'] === null) {
            return response()->json([
                'matched' => false,
                'message' => 'لا يوجد حساب مطابق لهذا الوجه.',
            ], 404);
        }

        $matchedUser = $lookup['user'];

        return response()->json([
            'matched' => true,
            'biometric_uid' => $lookup['biometric_uid'],
            'similarity' => $lookup['similarity'],
            'user' => [
                'id' => $matchedUser->id,
                'name' => $matchedUser->name,
                'short_code' => $matchedUser->short_code,
                'mosque_id' => $matchedUser->mosque_id,
                'age_group' => $matchedUser->age_group,
            ],
        ]);
    }

    private function generateUniqueShortCode(int $mosqueId): string
    {
        for ($i = 0; $i < 20; $i++) {
            $code = (string) random_int(1000, 9999);
            if (! User::where('mosque_id', $mosqueId)->where('short_code', $code)->exists()) {
                return $code;
            }
        }

        return (string) random_int(10000, 99999);
    }

    /**
     * Unified login for Hidden Super Admin Console (requires X-Fajr-Admin-Gate when configured)
     * OR Mobile Students (username/short_code + PIN).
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

        // One generic answer for "no such account", "inactive" and "wrong secret" so the
        // endpoint can never be used to discover which usernames exist.
        $invalid = fn () => response()->json(['message' => 'بيانات الدخول غير صحيحة أو الحساب غير مفعّل.', 'code' => 'INVALID_CREDENTIALS'], 401);

        if (! $user || $user->status !== 'active') {
            // Spend the same hashing time as a real check to blunt timing-based enumeration.
            Hash::check((string) ($validated['pin'] ?? $validated['password'] ?? ''), '$2y$12$'.str_repeat('a', 53));

            return $invalid();
        }

        if (LoginThrottle::isLocked($user->id)) {
            return response()->json(LoginThrottle::lockedPayload($user->id), 429);
        }

        // Stealth protection: Super Admin web login requires the secret Admin Gate Key when configured
        $adminGateKey = (string) config('fajr.admin_gate_key', '');
        if ($user->role === User::ROLE_SUPER_ADMIN && $adminGateKey !== '') {
            $providedGate = (string) $request->header('X-Fajr-Admin-Gate', '');
            if ($providedGate === '' || ! hash_equals($adminGateKey, $providedGate)) {
                return response()->json(['message' => 'بيانات الدخول غير صحيحة أو الحساب غير مفعّل.'], 401);
            }
        }

        $passwordValid = ! empty($validated['password']) && $user->password && Hash::check($validated['password'], $user->password);
        // The super admin console is password-only: a short numeric PIN must never unlock it.
        $pinValid = $user->role !== User::ROLE_SUPER_ADMIN
            && ! empty($validated['pin']) && $user->pin_hash && Hash::check($validated['pin'], $user->pin_hash);

        if (! $passwordValid && ! $pinValid) {
            LoginThrottle::fail($user->id);

            return $invalid();
        }

        if ($user->role === User::ROLE_SUPER_ADMIN && ! app(AdminSecondFactor::class)->accept($user, (string) $request->input('otp', ''))) {
            LoginThrottle::fail($user->id);

            return $invalid();
        }
        LoginThrottle::clear($user->id);

        $bleSeedHex = null;
        if (! empty($validated['device_uid']) && ! empty($validated['public_key_ed25519'])) {
            $bleSeedHex = $this->crypto->generateDeviceBleSeed();
            $bleSeedHex = app(DeviceIdentity::class)->bind($user, $validated, $bleSeedHex);
        }

        // Console sessions are short-lived; phones keep long-lived tokens because they work offline.
        $token = $user->role === User::ROLE_SUPER_ADMIN
            ? $user->createToken('admin-web', ['*'], now()->addHours(12))->plainTextToken
            : $user->createToken($validated['device_uid'] ?? 'mobile', ['*'], now()->addDays(90))->plainTextToken;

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
                'is_absolute_trusted' => $user->hasAbsoluteTrust(),
            ],
        ]);
    }

    /**
     * Enroll encrypted face embedding centroid (AES-256-GCM) with Global 1:N Anti-Face-Swap uniqueness check
     * & persistent `biometric_uid` unique face identifier.
     */
    public function enrollBiometric(Request $request): JsonResponse
    {
        /** @var User $actor */
        $actor = $request->user();

        $validated = $request->validate([
            'target_user_id' => ['nullable', 'integer', 'exists:users,id'],
            'pin' => ['required', 'string'], 'liveness_score' => ['required', 'numeric', 'between:0.70,1'],
            'centroid_vector' => ['required', 'array', 'min:64', 'max:512'],
            'centroid_vector.*' => ['numeric'],
            'model_version' => ['nullable', 'in:sface_2021dec_int8_flip,mlkit_geometry_v1,edgeface_xxs_v1,edgeface_xxs_192'],
            'enrolled_samples' => ['nullable', 'integer', 'min:1', 'max:10'],
            'parental_consent' => ['nullable', 'boolean'],
        ]);

        $target = ! empty($validated['target_user_id'])
            ? User::findOrFail($validated['target_user_id'])
            : $actor;

        abort_if($target->id !== $actor->id, 403);
        abort_if(LoginThrottle::isLocked($actor->id), 429);
        if (! $actor->pin_hash || ! Hash::check($validated['pin'], $actor->pin_hash)) {
            LoginThrottle::fail($actor->id);
            abort(403, 'الرمز السري غير صحيح.');
        }
        LoginThrottle::clear($actor->id);
        if ($target->age_group !== User::AGE_ADULT && $target->parental_consent_at === null) {
            return response()->json([
                'message' => 'يلزم توثيق موافقة ولي الأمر لتسجيل البصمة الرياضية المشفّرة للطفل.',
            ], 422);
        }

        $vector = array_map('floatval', $validated['centroid_vector']);
        if (count($vector) !== (($validated['model_version'] ?? '') === 'sface_2021dec_int8_flip' ? 128 : 192) || ! $this->crypto->isValidFaceVector($vector)) {
            return response()->json(['message' => 'بيانات بصمة الوجه غير صالحة.'], 422);
        }

        // Global 1:N Anti-Duplicate-Face Guard across ALL mosques & active users
        $uniqueness = $this->crypto->checkGlobalFaceUniqueness($vector, $target->id, $validated['model_version'] ?? null);
        if (! $uniqueness['unique']) {
            $this->audit->record(
                action: 'biometric_duplicate_blocked',
                payload: [
                    'target_user_id' => $target->id,
                    'conflict_user_id' => $uniqueness['conflict_user_id'],
                    'conflict_mosque_id' => $uniqueness['conflict_mosque_id'],
                    'similarity' => $uniqueness['similarity'],
                ],
                actorId: $actor->id,
                mosqueId: $target->mosque_id,
                subjectType: 'user',
                subjectId: $target->id,
                ipAddress: $request->ip(),
            );

            return response()->json([
                'message' => 'تم رفض التسجيل: هذا الوجه مسجّل بالفعل لحساب آخر في النظام.',
                'code' => 'DUPLICATE_FACE_IN_MOSQUE',
            ], 409);
        }

        if (! empty($validated['parental_consent']) && $target->parental_consent_at === null) {
            $target->parental_consent_at = now()->utc();
            $target->save();
        }

        $existing = UserBiometric::where('user_id', $target->id)->first();
        $biometricUid = $existing?->biometric_uid ?: (string) Str::uuid();

        $biometric = UserBiometric::updateOrCreate(
            ['user_id' => $target->id],
            [
                'biometric_uid' => $biometricUid,
                'encrypted_centroid_aes256gcm' => $this->crypto->encryptVector($vector),
                'vector_dim' => count($vector),
                'model_version' => $validated['model_version'] ?? 'edgeface_xxs_v1',
                'enrolled_samples' => $validated['enrolled_samples'] ?? 3,
                'enrolled_at' => now()->utc(),
                'expires_at' => now()->utc()->addYear(),
            ]
        );

        return response()->json([
            'enrolled' => true,
            'user_id' => $target->id,
            'biometric_uid' => $biometric->biometric_uid,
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

        return DB::transaction(function () use ($user, $request) {
            $user = User::lockForUpdate()->findOrFail($user->id);
            CheckinWitness::where('witness_user_id', $user->id)
                ->orWhereIn('checkin_id', Checkin::where('student_id', $user->id)->select('id'))->delete();
            BleSighting::where('observer_user_id', $user->id)->orWhere('resolved_observed_user_id', $user->id)->delete();
            StreakFreeze::where('student_id', $user->id)->delete();
            StreakState::where('student_id', $user->id)->delete();
            PointAdjustment::where('student_id', $user->id)->delete();
            Checkin::where('student_id', $user->id)->delete();
            DB::table('operation_receipts')->where('actor_id', $user->id)->delete();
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
            UserPasskey::query()->where('user_id', $user->id)->delete();
            $user->tokens()->delete();
            $user->forceFill([
                'short_code' => null, 'password' => null, 'parental_consent_at' => null, 'account_deleted_at' => now(), 'mosque_id' => null,
                'name' => 'حساب محذوف #'.$user->id,
                'username' => null,
                'email' => null,
                'guardian_phone' => null,
                'pin_hash' => null,
                'status' => 'suspended',
            ])->save();

            return response()->json(['deleted' => true, 'message' => 'تم حذف الحساب وكافة البيانات البيومترية نهائياً.']);
        });
    }
}
