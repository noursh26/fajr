<?php

namespace App\Services;

use App\Models\CheckinWitness;
use App\Models\User;
use App\Models\UserBiometric;
use App\Models\UserDevice;
use Illuminate\Support\Facades\Crypt;
use ParagonIE\PQCrypto\MLDSA44\Signature as MlDsa44Signature;
use ParagonIE\PQCrypto\MLDSA44\VerificationKey as MlDsa44VerificationKey;

class CryptoEnvelopeService
{
    public const BLE_MAGIC_HEX = 'fa1b';

    public const BLE_SLOT_SECONDS = 15;

    public const FACE_UNIQUE_THRESHOLD = 0.72;

    public const FACE_MATCH_THRESHOLD = 0.58;

    /**
     * On-device geometric descriptors (used when no recognition model is bundled) share a
     * common shape bias, so different people score much higher than with a learned embedding.
     * They are only ever compared with vectors of the same model and with stricter thresholds.
     */
    public const GEOMETRY_MODEL_PREFIX = 'mlkit_geometry';

    public const GEOMETRY_UNIQUE_THRESHOLD = 0.985;

    public const GEOMETRY_MATCH_THRESHOLD = 0.95;

    /**
     * Decision thresholds per face model (cosine of L2-normalised vectors), keyed by
     * model_version prefix. Keep in step with mobile/lib/core/ai/face_model_spec.dart.
     *
     * - sface_*: OpenCV Zoo SFace (Apache-2.0), flip-averaged 128-d embedding. OpenCV's
     *   balanced LFW threshold is 0.363; enrolment and probes are averages of several
     *   aligned frontal frames, so stricter cut-offs keep false accepts rare.
     * - mlkit_geometry*: on-device geometric fallback, where strangers already score high.
     *
     * @var array<string, array{unique: float, match: float}>
     */
    public const FACE_MODELS = [
        'sface_' => ['unique' => 0.48, 'match' => 0.40],
        self::GEOMETRY_MODEL_PREFIX => ['unique' => self::GEOMETRY_UNIQUE_THRESHOLD, 'match' => self::GEOMETRY_MATCH_THRESHOLD],
    ];

    public function isGeometryModel(?string $modelVersion): bool
    {
        return $modelVersion !== null && str_starts_with($modelVersion, self::GEOMETRY_MODEL_PREFIX);
    }

    /** @return array{unique: float, match: float} */
    public function faceModelThresholds(?string $modelVersion): array
    {
        foreach (self::FACE_MODELS as $prefix => $thresholds) {
            if ($modelVersion !== null && str_starts_with($modelVersion, $prefix)) {
                return $thresholds;
            }
        }

        return ['unique' => self::FACE_UNIQUE_THRESHOLD, 'match' => self::FACE_MATCH_THRESHOLD];
    }

    /** Similarity at or above which two faces are treated as the same person (another account). */
    public function uniqueThreshold(?string $modelVersion): float
    {
        return $this->faceModelThresholds($modelVersion)['unique'];
    }

    /** Similarity at or above which a probe matches the account's own enrolled face. */
    public function matchThreshold(?string $modelVersion): float
    {
        return $this->faceModelThresholds($modelVersion)['match'];
    }

    public const MAX_MINORS_PER_GUARDIAN = 8;

    /**
     * Generate the 16-byte (128-bit) cross-platform Rotating BLE Service UUID.
     * Layout: [2B magic 0xFA1A][2B mosque_id][3B user_id][3B time_slot][6B HMAC-SHA256].
     * Works identically on Android, iOS foreground, and Huawei without GATT pairing.
     */
    public function generateBleUuid(string $seedHex, int $mosqueId, int $userId, int $timeSlot): string
    {
        $mac = hash_hmac('sha256', "fajr:presence:v2:$mosqueId:$userId:$timeSlot", hex2bin($seedHex));
        $hex = 'fa1b'.sprintf('%06x', $timeSlot & 0xFFFFFF).substr($mac, 0, 22);

        return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split($hex, 4));
    }

    private function legacyBleUuid(string $seedHex, int $mosqueId, int $userId, int $timeSlot): string
    {
        $seedBin = hex2bin($seedHex) ?: hash('sha256', $seedHex, true);
        $headerBin = pack(
            'nnCCC',
            0xFA1A,
            $mosqueId & 0xFFFF,
            ($userId >> 16) & 0xFF,
            ($userId >> 8) & 0xFF,
            $userId & 0xFF
        );
        $slotBin = pack(
            'CCC',
            ($timeSlot >> 16) & 0xFF,
            ($timeSlot >> 8) & 0xFF,
            $timeSlot & 0xFF
        );

        $mac = substr(hash_hmac('sha256', $headerBin.$slotBin, $seedBin, true), 0, 6);
        $raw16 = $headerBin.$slotBin.$mac;
        $hex = bin2hex($raw16);

        return sprintf(
            '%s-%s-%s-%s-%s',
            substr($hex, 0, 8),
            substr($hex, 8, 4),
            substr($hex, 12, 4),
            substr($hex, 16, 4),
            substr($hex, 20, 12)
        );
    }

    /**
     * Parse and cryptographically verify a 16-byte Rotating BLE Service UUID against active device seeds.
     *
     * @return array{valid: bool, mosque_id?: int, user_id?: int, time_slot?: int}
     */
    public function verifyBleUuid(string $uuid, int $expectedMosqueId, ?int $expectedTimeSlot = null): array
    {
        $hex = strtolower(str_replace('-', '', trim($uuid)));
        if (strlen($hex) !== 32 || ! ctype_xdigit($hex)) {
            return ['valid' => false];
        }

        if (str_starts_with($hex, 'fa1b')) {
            $expectedTimeSlot ??= intdiv(time(), self::BLE_SLOT_SECONDS);
            $slot = hexdec(substr($hex, 4, 6));
            $sent = null;
            for ($offset = -2; $offset <= 2; $offset++) {
                if ((($expectedTimeSlot + $offset) & 0xFFFFFF) === $slot) {
                    $sent = $expectedTimeSlot + $offset;
                }
            }
            if ($sent === null) {
                return ['valid' => false];
            }
            $map = once(function () use ($expectedMosqueId, $sent) {
                $lookup = [];
                $devices = UserDevice::where('is_active', true)->whereHas('user', fn ($q) => $q
                    ->where('mosque_id', $expectedMosqueId)->where('status', 'active'))->cursor();
                foreach ($devices as $device) {
                    $seed = $this->decryptSeed($device->ble_ephemeral_seed_encrypted);
                    $lookup[str_replace('-', '', $this->generateBleUuid($seed, $expectedMosqueId, $device->user_id, $sent))] = $device->user_id;
                }

                return $lookup;
            });

            return isset($map[$hex]) ? ['valid' => true, 'mosque_id' => $expectedMosqueId, 'user_id' => $map[$hex], 'time_slot' => $slot] : ['valid' => false];
        }

        if (substr($hex, 0, 4) !== 'fa1a') {
            return ['valid' => false];
        }

        $mosqueId = hexdec(substr($hex, 4, 4));
        $userId = hexdec(substr($hex, 8, 6));
        $slotLow24 = hexdec(substr($hex, 14, 6));
        $providedMacHex = substr($hex, 20, 12);

        if ($mosqueId !== ($expectedMosqueId & 0xFFFF)) {
            return ['valid' => false];
        }

        if ($expectedTimeSlot !== null) {
            $expectedLow24 = $expectedTimeSlot & 0xFFFFFF;
            $delta = abs($slotLow24 - $expectedLow24);
            // Allow +/- 2 slots (30 seconds grace for clock skew / BLE scan buffer)
            if ($delta > 2 && $delta < (0x1000000 - 2)) {
                return ['valid' => false];
            }
        }

        $devices = UserDevice::query()
            ->where('user_id', $userId)
            ->where('is_active', true)
            ->get();

        foreach ($devices as $device) {
            $seedHex = $this->decryptSeed($device->ble_ephemeral_seed_encrypted);
            $expectedUuid = $this->legacyBleUuid($seedHex, $mosqueId, $userId, $slotLow24);
            $expectedMacHex = substr(str_replace('-', '', $expectedUuid), 20, 12);

            if (hash_equals($expectedMacHex, $providedMacHex)) {
                return [
                    'valid' => true,
                    'mosque_id' => $expectedMosqueId,
                    'user_id' => $userId,
                    'time_slot' => $slotLow24,
                ];
            }
        }

        return ['valid' => false];
    }

    /**
     * Crypto-Agile signature verification: supports `ed25519` and hybrid `ed25519+ml-dsa-44` (NIST FIPS 204).
     */
    public function verifyDeviceSignature(
        UserDevice $device,
        string $payload,
        string $ed25519SigB64,
        ?string $mlDsa44SigB64 = null,
    ): bool {
        $edSig = base64_decode($ed25519SigB64, true);
        $edPub = base64_decode($device->public_key_ed25519, true);

        if ($edSig === false || $edPub === false || strlen($edSig) !== SODIUM_CRYPTO_SIGN_BYTES || strlen($edPub) !== SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES) {
            return false;
        }

        if (! sodium_crypto_sign_verify_detached($edSig, $payload, $edPub)) {
            return false;
        }

        if ($device->sig_alg === 'ed25519+ml-dsa-44') {
            if (! $mlDsa44SigB64 || ! $device->public_key_mldsa44) {
                return false;
            }
            $pqSigBytes = base64_decode($mlDsa44SigB64, true);
            $pqPubBytes = base64_decode($device->public_key_mldsa44, true);
            if ($pqSigBytes === false || $pqPubBytes === false) {
                return false;
            }

            try {
                $vk = MlDsa44VerificationKey::fromBytes($pqPubBytes);
                $sig = MlDsa44Signature::fromBytes($pqSigBytes);

                return $vk->verify($sig, $payload, 'fajr-outbox-v1');
            } catch (\Throwable) {
                return false;
            }
        }

        return true;
    }

    public function generateDeviceBleSeed(): string
    {
        return bin2hex(random_bytes(32));
    }

    public function encryptSeed(string $seedHex): string
    {
        return Crypt::encryptString($seedHex);
    }

    public function decryptSeed(string $encrypted): string
    {
        return Crypt::decryptString($encrypted);
    }

    /**
     * Encrypt a normalized numerical face embedding vector using AES-256-GCM (quantum-resistant symmetric).
     *
     * @param  list<float>  $vector
     */
    public function encryptVector(array $vector): string
    {
        $key = hash('sha3-256', (string) config('app.key').'|fajr-biometrics-aes256gcm', true);
        $iv = random_bytes(12);
        $plaintext = json_encode($vector, JSON_THROW_ON_ERROR);
        $tag = '';

        $ciphertext = openssl_encrypt($plaintext, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag);

        return base64_encode($iv.$tag.$ciphertext);
    }

    /**
     * Decrypt an AES-256-GCM encrypted face embedding vector.
     *
     * @return list<float>
     */
    public function decryptVector(string $blob): array
    {
        $raw = base64_decode($blob, true);
        if ($raw === false || strlen($raw) < 28) {
            return [];
        }

        $key = hash('sha3-256', (string) config('app.key').'|fajr-biometrics-aes256gcm', true);
        $iv = substr($raw, 0, 12);
        $tag = substr($raw, 12, 16);
        $ciphertext = substr($raw, 28);

        $plaintext = openssl_decrypt($ciphertext, 'aes-256-gcm', $key, OPENSSL_RAW_DATA, $iv, $tag);
        if ($plaintext === false) {
            return [];
        }

        $decoded = json_decode($plaintext, true);

        return is_array($decoded) ? array_map('floatval', $decoded) : [];
    }

    /**
     * L2-normalized cosine similarity in [-1.0, 1.0].
     *
     * @param  list<float>  $a
     * @param  list<float>  $b
     */
    public function cosineSimilarity(array $a, array $b): float
    {
        // Vectors of different lengths come from different models and are never comparable.
        $n = count($a);
        if ($n === 0 || $n !== count($b)) {
            return 0.0;
        }

        $dot = 0.0;
        $normA = 0.0;
        $normB = 0.0;

        for ($i = 0; $i < $n; $i++) {
            $va = (float) $a[$i];
            $vb = (float) $b[$i];
            $dot += $va * $vb;
            $normA += $va * $va;
            $normB += $vb * $vb;
        }

        if ($normA <= 0.0 || $normB <= 0.0) {
            return 0.0;
        }

        return round($dot / (sqrt($normA) * sqrt($normB)), 4);
    }

    /**
     * Validate that a face embedding vector is non-degenerate (non-zero norm & non-constant variance).
     *
     * @param  list<float>  $vector
     */
    public function isValidFaceVector(array $vector): bool
    {
        $n = count($vector);
        if ($n < 64 || $n > 512) {
            return false;
        }

        $sum = 0.0;
        $sumSq = 0.0;
        foreach ($vector as $v) {
            if (! is_finite($v)) {
                return false;
            }
            $sum += $v;
            $sumSq += $v * $v;
        }

        $norm = sqrt($sumSq);
        if ($norm < 1e-4) {
            return false;
        }

        $mean = $sum / $n;
        $variance = ($sumSq / $n) - ($mean * $mean);

        return $variance > 1e-6;
    }

    /**
     * System-wide Anti-Duplicate-Face Guard (1:N Global Uniqueness across ALL mosques):
     * Guarantees every newly registered or enrolled account belongs to a genuinely NEW face.
     *
     * @param  list<float>  $newVector
     * @return array{unique: bool, conflict_user_id: int|null, conflict_mosque_id: int|null, similarity: float}
     */
    public function checkGlobalFaceUniqueness(array $newVector, ?int $excludeUserId = null, ?string $modelVersion = null): array
    {
        $threshold = $this->uniqueThreshold($modelVersion);
        $query = UserBiometric::query()
            ->when($modelVersion !== null, fn ($q) => $q->where('model_version', $modelVersion))
            ->whereHas('user', function ($q) use ($excludeUserId) {
                $q->where('status', 'active');
                if ($excludeUserId !== null) {
                    $q->where('id', '!=', $excludeUserId);
                }
            })
            ->with('user:id,mosque_id');

        foreach ($query->cursor() as $other) {
            $vec = $this->decryptVector($other->encrypted_centroid_aes256gcm);
            $sim = $this->cosineSimilarity($newVector, $vec);
            if ($sim >= $threshold) {
                return [
                    'unique' => false,
                    'conflict_user_id' => $other->user_id,
                    'conflict_mosque_id' => $other->user?->mosque_id,
                    'similarity' => $sim,
                ];
            }
        }

        return [
            'unique' => true,
            'conflict_user_id' => null,
            'conflict_mosque_id' => null,
            'similarity' => 0.0,
        ];
    }

    /**
     * Face-as-Unique-Identifier Lookup (1:N Global Match across ALL active accounts):
     * Identifies the single unique active user whose encrypted centroid matches the live probe.
     *
     * @param  list<float>  $probeVector
     * @return array{matched: bool, user: User|null, biometric_uid: string|null, similarity: float}
     */
    public function identifyUserByFace(
        array $probeVector,
        ?float $threshold = null,
        ?int $mosqueId = null,
        ?string $modelVersion = null,
    ): array {
        $threshold ??= $this->uniqueThreshold($modelVersion);
        $query = UserBiometric::query()
            ->when($modelVersion !== null, fn ($q) => $q->where('model_version', $modelVersion))
            ->whereHas('user', function ($q) use ($mosqueId) {
                $q->where('status', 'active');
                if ($mosqueId !== null) {
                    $q->where('mosque_id', $mosqueId);
                }
            })
            ->with('user');

        $bestBiometric = null;
        $bestSim = -1.0;

        foreach ($query->cursor() as $bio) {
            $vec = $this->decryptVector($bio->encrypted_centroid_aes256gcm);
            $sim = $this->cosineSimilarity($probeVector, $vec);
            if ($sim > $bestSim) {
                $bestSim = $sim;
                $bestBiometric = $bio;
            }
        }

        if ($bestBiometric !== null && $bestSim >= $threshold && $bestBiometric->user !== null) {
            return [
                'matched' => true,
                'user' => $bestBiometric->user,
                'biometric_uid' => $bestBiometric->biometric_uid,
                'similarity' => $bestSim,
            ];
        }

        return [
            'matched' => false,
            'user' => null,
            'biometric_uid' => null,
            'similarity' => max(0.0, $bestSim),
        ];
    }

    /**
     * Guardian Face Verification for Minors (`child`, `middle`, `high`):
     * 1. Guardian face vector must be valid & non-degenerate.
     * 2. Guardian face MUST NOT match the minor's own face (prevents self-faking).
     * 3. Guardian face MUST NOT belong to another registered minor account (prevents friend-faking).
     * 4. One real parent/guardian MAY approve multiple children (up to MAX_MINORS_PER_GUARDIAN).
     *
     * @param  list<float>  $studentVector
     * @param  list<float>  $guardianVector
     * @return array{valid: bool, code: string|null, message: string|null, matched_adult_user_id: int|null, existing_minors_count: int}
     */
    public function validateGuardianFaceForMinor(array $studentVector, array $guardianVector, ?string $modelVersion = null): array
    {
        $threshold = $this->uniqueThreshold($modelVersion);
        if (! $this->isValidFaceVector($guardianVector)) {
            return [
                'valid' => false,
                'code' => 'INVALID_GUARDIAN_FACE',
                'message' => 'بيانات بصمة وجه ولي الأمر غير صالحة — يرجى التصوير المباشر في إضاءة واضحة.',
                'matched_adult_user_id' => null,
                'existing_minors_count' => 0,
            ];
        }

        if ($this->cosineSimilarity($studentVector, $guardianVector) >= $threshold) {
            return [
                'valid' => false,
                'code' => 'GUARDIAN_FACE_SAME_AS_STUDENT',
                'message' => 'لا يمكن استخدام نفس وجه الطالب كوجه لولي الأمر — يلزم حضور ولي الأمر أمام الكاميرا.',
                'matched_adult_user_id' => null,
                'existing_minors_count' => 0,
            ];
        }

        $matchedAdultUserId = null;

        // Check whether the guardian face matches any registered user (reject if minor; link if adult)
        $usersWithFace = UserBiometric::query()
            ->when($modelVersion !== null, fn ($q) => $q->where('model_version', $modelVersion))
            ->whereHas('user', fn ($q) => $q->where('status', 'active'))
            ->with('user:id,age_group')
            ->cursor();

        foreach ($usersWithFace as $bio) {
            $vec = $this->decryptVector($bio->encrypted_centroid_aes256gcm);
            $sim = $this->cosineSimilarity($guardianVector, $vec);
            if ($sim >= $threshold) {
                if ($bio->user && $bio->user->age_group !== User::AGE_ADULT) {
                    return [
                        'valid' => false,
                        'code' => 'GUARDIAN_CANNOT_BE_MINOR',
                        'message' => 'تم رفض التوثيق: الوجه المقدّم كولي أمر يعود لحساب قاصر مسجّل — يلزم وجه ولي أمر بالغ.',
                        'matched_adult_user_id' => null,
                        'existing_minors_count' => 0,
                    ];
                }
                $matchedAdultUserId = $bio->user_id;
                break;
            }
        }

        // Count how many active minors this guardian has already verified (allows families, blocks bulk abuse)
        $existingMinors = 0;
        $guardianRecords = UserBiometric::query()
            ->whereNotNull('guardian_encrypted_centroid_aes256gcm')
            ->when($modelVersion !== null, fn ($q) => $q->where('model_version', $modelVersion))
            ->whereHas('user', fn ($q) => $q->where('status', 'active'))
            ->cursor();

        foreach ($guardianRecords as $rec) {
            $gVec = $this->decryptVector((string) $rec->guardian_encrypted_centroid_aes256gcm);
            if ($this->cosineSimilarity($guardianVector, $gVec) >= $threshold) {
                $existingMinors++;
            }
        }

        if ($existingMinors >= self::MAX_MINORS_PER_GUARDIAN) {
            return [
                'valid' => false,
                'code' => 'GUARDIAN_MINOR_LIMIT_REACHED',
                'message' => 'تجاوز هذا الولي الحد الأقصى المسموح لتسجيل القُصَّر تلقائياً — يرجى مراجعة المشرف.',
                'matched_adult_user_id' => $matchedAdultUserId,
                'existing_minors_count' => $existingMinors,
            ];
        }

        return [
            'valid' => true,
            'code' => null,
            'message' => null,
            'matched_adult_user_id' => $matchedAdultUserId,
            'existing_minors_count' => $existingMinors,
        ];
    }

    /**
     * Anti-Face-Swap Guard #1 (1:N Mosque Uniqueness):
     * Reject enrolling a face that already belongs to another student in the same mosque.
     *
     * @param  list<float>  $newVector
     * @return array{unique: bool, conflict_user_id: int|null, similarity: float}
     */
    public function checkMosqueFaceUniqueness(int $mosqueId, int $userId, array $newVector, ?string $modelVersion = null): array
    {
        $threshold = $this->uniqueThreshold($modelVersion);
        $others = UserBiometric::query()
            ->when($modelVersion !== null, fn ($q) => $q->where('model_version', $modelVersion))
            ->whereHas('user', fn ($q) => $q->where('mosque_id', $mosqueId)->where('id', '!=', $userId))
            ->get();

        foreach ($others as $other) {
            $vec = $this->decryptVector($other->encrypted_centroid_aes256gcm);
            $sim = $this->cosineSimilarity($newVector, $vec);
            if ($sim >= $threshold) {
                return [
                    'unique' => false,
                    'conflict_user_id' => $other->user_id,
                    'similarity' => $sim,
                ];
            }
        }

        return ['unique' => true, 'conflict_user_id' => null, 'similarity' => 0.0];
    }

    /**
     * Anti-Face-Swap Guard #2 (Same-Day Cross-Student Reuse Detection):
     * Detect if the exact same live face was used to check in two different students on the same Fajr.
     *
     * @param  list<float>  $probeVector
     * @return array{reused: bool, conflict_student_id: int|null, similarity: float}
     */
    public function checkSameDayFaceReuse(int $mosqueId, string $fajrDate, int $targetStudentId, array $probeVector, ?string $modelVersion = null, bool $isTest = false): array
    {
        $threshold = $this->uniqueThreshold($modelVersion);
        $existingWitnesses = CheckinWitness::query()
            ->whereNotNull('face_probe_encrypted')
            ->whereHas('checkin', function ($q) use ($mosqueId, $fajrDate, $targetStudentId, $isTest) {
                $q->where('checked_in_mosque_id', $mosqueId)->where('is_test', $isTest)
                    ->whereDate('fajr_date', $fajrDate)
                    ->where('student_id', '!=', $targetStudentId);
            })
            ->with('checkin:id,student_id')
            ->get();

        foreach ($existingWitnesses as $w) {
            $existingVec = $this->decryptVector($w->face_probe_encrypted);
            $sim = $this->cosineSimilarity($probeVector, $existingVec);
            if ($sim >= $threshold) {
                return [
                    'reused' => true,
                    'conflict_student_id' => $w->checkin?->student_id,
                    'similarity' => $sim,
                ];
            }
        }

        return ['reused' => false, 'conflict_student_id' => null, 'similarity' => 0.0];
    }

    /**
     * Verify a live probe face vector against both:
     * 1. Not belonging to the recorder themselves (Anti-Self-Substitution)
     * 2. Matching the target student's enrolled centroid (1:1 Match)
     *
     * @param  list<float>  $probeVector
     * @return array{matched: bool, self_substitution: bool, similarity: float}
     */
    public function verifyPeerFaceProbe(User $recorder, User $targetStudent, array $probeVector): array
    {
        if ($recorder->biometric) {
            $recorderVec = $this->decryptVector($recorder->biometric->encrypted_centroid_aes256gcm);
            $selfSim = $this->cosineSimilarity($probeVector, $recorderVec);
            if ($selfSim >= $this->uniqueThreshold($recorder->biometric->model_version)) {
                return [
                    'matched' => false,
                    'self_substitution' => true,
                    'similarity' => $selfSim,
                ];
            }
        }

        if (! $targetStudent->biometric) {
            return ['matched' => false, 'self_substitution' => false, 'similarity' => 0.0];
        }

        $targetVec = $this->decryptVector($targetStudent->biometric->encrypted_centroid_aes256gcm);
        $sim = $this->cosineSimilarity($probeVector, $targetVec);

        return [
            'matched' => $sim >= $this->matchThreshold($targetStudent->biometric->model_version),
            'self_substitution' => false,
            'similarity' => $sim,
        ];
    }

    /** A rival member must trail the matched friend by at least this much similarity. */
    public const PEER_AMBIGUITY_MARGIN = 0.05;

    /**
     * True when the probe looks as much like another enrolled member of the mosque as like
     * the chosen friend, so the check-in could land on the wrong person. Mirrors the phone's
     * offline check (which is slightly stricter, so what passes there passes here).
     *
     * @param  list<float>  $probeVector
     */
    public function isAmbiguousPeerMatch(int $mosqueId, User $recorder, User $target, array $probeVector, float $targetSimilarity): bool
    {
        $model = $target->biometric?->model_version;
        $match = $this->matchThreshold($model);
        $rivals = UserBiometric::query()
            ->where('model_version', $model)
            ->whereNotIn('user_id', [$target->id, $recorder->id])
            ->whereHas('user', fn ($q) => $q->where('mosque_id', $mosqueId)->where('status', 'active'))
            ->get(['user_id', 'encrypted_centroid_aes256gcm']);

        foreach ($rivals as $rival) {
            $sim = $this->cosineSimilarity($probeVector, $this->decryptVector($rival->encrypted_centroid_aes256gcm));
            if ($sim >= $match && $sim >= $targetSimilarity - self::PEER_AMBIGUITY_MARGIN) {
                return true;
            }
        }

        return false;
    }
}
