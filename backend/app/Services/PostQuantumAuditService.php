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
            DB::table('decision_locks')->where('scope', 'audit')->lockForUpdate()->first();
            $previous = AuditChainEntry::query()->latest('id')->lockForUpdate()->first();
            $prevHash = $previous ? $previous->entry_hash_sha3 : str_repeat('0', 64);

            $createdAt = now()->utc()->startOfSecond();
            $identity = [$actorId, $mosqueId];
            $entryHash = $this->digest([$prevHash, $action, $identity, $subjectType, $subjectId, $createdAt->toIso8601String(), $payload, $ipAddress]);
            $pqcSig = $this->getSigningKey()->sign($entryHash, self::CONTEXT);

            return AuditChainEntry::create([
                'actor_id' => $actorId,
                'mosque_id' => $mosqueId,
                'action' => $action,
                'subject_type' => $subjectType,
                'subject_id' => $subjectId,
                'format_version' => 2, 'identity_snapshot' => $identity,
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
    private function digest(array $fields): string
    {
        $sort = function (&$value) use (&$sort) {
            if (! is_array($value)) {
                return;
            }
            if (! array_is_list($value)) {
                ksort($value, SORT_STRING);
            }
            foreach ($value as &$item) {
                $sort($item);
            }
        };
        $sort($fields);

        return hash('sha3-256', 'fajr:audit:v2:'.json_encode($fields, JSON_THROW_ON_ERROR | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
    }

    private function legacyDigest(AuditChainEntry $row, string $previous, string $timestamp): string
    {
        $json = json_encode($row->payload_json, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
        $digest = fn ($actor, $mosque) => hash('sha3-256', implode('|', [
            $previous, $row->action, $actor, $mosque, $row->subject_type, $row->subject_id, $timestamp, $json,
        ]));
        $original = $digest($row->actor_id, $row->mosque_id);
        if (hash_equals($original, $row->entry_hash_sha3)) {
            return $original;
        }

        // V1 used nullable foreign keys. A deleted subject may still be identified
        // by the original event. Its signed digest and signature must both match.
        $actor = $row->actor_id;
        if ($actor === null && $row->subject_type === 'user' && $row->subject_id &&
            ! DB::table('users')->where('id', $row->subject_id)->exists()) {
            $actor = $row->subject_id;
        }
        $mosque = $row->mosque_id;
        if ($mosque === null) {
            $ref = $row->subject_type === 'mosque' ? $row->subject_id : ($row->payload_json['mosque_id'] ?? null);
            if ($ref && ! DB::table('mosques')->where('id', $ref)->exists()) {
                $mosque = $ref;
            }
        }

        return $digest($actor, $mosque);
    }

    public function verifyChain(int $limit = 500): array
    {
        $last = AuditChainEntry::max('id') ?? 0;
        $query = AuditChainEntry::where('id', '<=', $last);
        $total = $query->count();
        $vk = $this->getVerificationKey();
        $previous = str_repeat('0', 64);
        $checked = 0;
        foreach ($query->orderBy('id')->limit(max(0, $limit))->cursor() as $row) {
            $checked++;
            $ok = false;
            try {
                $timestamp = $row->created_at->copy()->utc()->toIso8601String();
                if ($row->format_version === 2) {
                    $identity = $row->identity_snapshot;
                    $matches = ($row->actor_id === null || $row->actor_id === $identity[0]) &&
                            ($row->mosque_id === null || $row->mosque_id === $identity[1]);
                    $hash = $this->digest([$previous, $row->action, $identity, $row->subject_type, $row->subject_id, $timestamp, $row->payload_json, $row->ip_address]);
                } elseif ($row->format_version === 1) {
                    $matches = true;
                    $hash = $this->legacyDigest($row, $previous, $timestamp);
                } else {
                    throw new \UnexpectedValueException;
                }
                $signature = base64_decode((string) $row->pqc_signature_b64, true);
                $ok = $matches && $row->prev_hash_sha3 === $previous && $row->pqc_alg === 'ML-DSA-65'
                    && hash_equals($hash, $row->entry_hash_sha3) && $signature &&
                    $vk->verify(Signature::fromBytes($signature), $hash, self::CONTEXT);
            } catch (\Throwable) {
                $ok = false;
            }
            if (! $ok) {
                return ['valid' => false, 'checked' => $checked, 'total' => $total, 'complete' => false, 'failed_entry_id' => $row->id, 'reason' => 'Audit content, link or signature could not be verified.'];
            }
            $previous = $row->entry_hash_sha3;
        }

        return ['valid' => true, 'checked' => $checked, 'total' => $total, 'complete' => $total === $checked, 'failed_entry_id' => null, 'reason' => null];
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
