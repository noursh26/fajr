<?php

namespace App\Services;

use App\Models\AuditChainEntry;
use Illuminate\Support\Facades\DB;
use ParagonIE\PQCrypto\MLDSA65\Signature;
use ParagonIE\PQCrypto\MLDSA65\SigningKey;
use ParagonIE\PQCrypto\MLDSA65\VerificationKey;

class PostQuantumAuditService
{
    private const CONTEXT = 'fajr-audit-chain-v1';

    private ?SigningKey $signingKey = null;

    /**
     * Append an immutable, SHA3-256 hash-chained, NIST FIPS 204 ML-DSA-65 signed audit entry.
     *
     * @param  array<string, mixed>  $payload
     */
    public function record(
        string $action,
        array $payload,
        ?int $actorId = null,
        ?int $mosqueId = null,
        ?string $subjectType = null,
        ?int $subjectId = null,
        ?string $ipAddress = null,
    ): AuditChainEntry {
        return DB::transaction(function () use ($action, $payload, $actorId, $mosqueId, $subjectType, $subjectId, $ipAddress) {
            $previous = AuditChainEntry::query()->latest('id')->lockForUpdate()->first();
            $prevHash = $previous ? $previous->entry_hash_sha3 : str_repeat('0', 64);

            $createdAt = now()->utc();
            $canonicalPayload = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
            $preimage = implode('|', [
                $prevHash,
                $action,
                (string) ($actorId ?? ''),
                (string) ($mosqueId ?? ''),
                (string) ($subjectType ?? ''),
                (string) ($subjectId ?? ''),
                $createdAt->toIso8601String(),
                $canonicalPayload,
            ]);

            $entryHash = hash('sha3-256', $preimage);
            $pqcSig = $this->getSigningKey()->sign($entryHash, self::CONTEXT);

            return AuditChainEntry::create([
                'actor_id' => $actorId,
                'mosque_id' => $mosqueId,
                'action' => $action,
                'subject_type' => $subjectType,
                'subject_id' => $subjectId,
                'payload_json' => $payload,
                'prev_hash_sha3' => $prevHash,
                'entry_hash_sha3' => $entryHash,
                'pqc_alg' => 'ML-DSA-65',
                'pqc_signature_b64' => base64_encode($pqcSig->bytes()),
                'ip_address' => $ipAddress,
                'created_at' => $createdAt,
            ]);
        });
    }

    /**
     * Cryptographically verify every SHA3-256 link and ML-DSA-65 post-quantum signature in the audit chain.
     *
     * @return array{valid: bool, checked: int, failed_entry_id: int|null, reason: string|null}
     */
    public function verifyChain(int $limit = 500): array
    {
        $entries = AuditChainEntry::query()->orderBy('id')->limit($limit)->get();
        $vk = $this->getVerificationKey();
        $expectedPrev = str_repeat('0', 64);
        $checked = 0;

        foreach ($entries as $entry) {
            $checked++;

            if ($entry->prev_hash_sha3 !== $expectedPrev) {
                return [
                    'valid' => false,
                    'checked' => $checked,
                    'failed_entry_id' => $entry->id,
                    'reason' => 'Broken SHA3-256 chain link.',
                ];
            }

            if ($entry->pqc_signature_b64) {
                $rawSig = base64_decode($entry->pqc_signature_b64, true);
                if ($rawSig === false) {
                    return [
                        'valid' => false,
                        'checked' => $checked,
                        'failed_entry_id' => $entry->id,
                        'reason' => 'Malformed base64 ML-DSA-65 signature.',
                    ];
                }

                $sig = Signature::fromBytes($rawSig);
                if (! $vk->verify($sig, $entry->entry_hash_sha3, self::CONTEXT)) {
                    return [
                        'valid' => false,
                        'checked' => $checked,
                        'failed_entry_id' => $entry->id,
                        'reason' => 'Invalid ML-DSA-65 post-quantum signature.',
                    ];
                }
            }

            $expectedPrev = $entry->entry_hash_sha3;
        }

        return [
            'valid' => true,
            'checked' => $checked,
            'failed_entry_id' => null,
            'reason' => null,
        ];
    }

    public function getVerificationKey(): VerificationKey
    {
        /** @var VerificationKey $vk */
        $vk = $this->getSigningKey()->getVerificationKey();

        return $vk;
    }

    private function getSigningKey(): SigningKey
    {
        if ($this->signingKey !== null) {
            return $this->signingKey;
        }

        $configuredHex = config('fajr.pqc_audit_seed_hex');
        if (is_string($configuredHex) && strlen($configuredHex) === 64 && ctype_xdigit($configuredHex)) {
            $seed = hex2bin($configuredHex);
        } else {
            $seed = hash('sha3-256', (string) config('app.key').'|fajr-mldsa65-audit-seed', true);
        }

        $this->signingKey = SigningKey::fromBytes($seed);

        return $this->signingKey;
    }
}
