<?php

namespace App\Services;

use App\Models\Mosque;
use Illuminate\Support\Facades\Cache;

/**
 * The mosque pack that phones pass to each other over Bluetooth.
 *
 * A phone that has not been online for a while still needs today's schedule (a
 * test window, a changed iqamah, a new member). Every member's phone keeps a
 * sealed copy of its mosque's pack and hands it to a phone holding an older one
 * during the check-in sweep.
 *
 * The pack is sealed here, on the server, so a phone can only relay it:
 *  - encrypted with AES-256-GCM under a key per mosque, which members receive
 *    in their own offline pack — outsiders and other mosques cannot read it;
 *  - signed with the server's Ed25519 key, so no phone can forge or edit it;
 *  - versioned by `issued_at_ms`, so a phone only takes a newer pack.
 * The same content keeps the same sealed bytes and version, so phones that
 * hold the same pack never trade it back and forth.
 */
class MeshPackService
{
    public const VERSION = 1;

    /** Domain-separation prefix of the signed bytes and of the AES additional data. */
    private const CONTEXT = 'fajr-mesh-pack';

    /** The key a member uses to open this mosque's pack (raw 32 bytes). */
    public function keyFor(Mosque $mosque): string
    {
        return hash_hmac('sha256', self::CONTEXT.'|key|v'.self::VERSION.'|'.$mosque->id, (string) config('app.key'), true);
    }

    /** The server's Ed25519 public key that phones pin to verify relayed packs. */
    public function publicKey(): string
    {
        return sodium_crypto_sign_publickey($this->keyPair());
    }

    /**
     * Seal [$content] for [$mosque]. Identical content returns the identical envelope.
     *
     * @param  array<string, mixed>  $content
     * @return array{v:int, mosque_id:int, issued_at_ms:int, nonce:string, ct:string, sig:string}
     */
    public function seal(Mosque $mosque, array $content): array
    {
        $plain = json_encode($content, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
        $cacheKey = 'fajr:meshpack:v'.self::VERSION.':'.$mosque->id.':'.hash('sha256', $plain);

        return Cache::remember($cacheKey, now()->addDays(2), function () use ($mosque, $plain) {
            $issuedAt = now()->utc()->getTimestampMs();
            $nonce = random_bytes(SODIUM_CRYPTO_AEAD_AES256GCM_NPUBBYTES);
            $ct = openssl_encrypt(
                gzencode($plain, 9),
                'aes-256-gcm',
                $this->keyFor($mosque),
                OPENSSL_RAW_DATA,
                $nonce,
                $tag,
                self::additionalData($mosque->id, $issuedAt),
                16,
            );
            $ct .= $tag;

            return [
                'v' => self::VERSION,
                'mosque_id' => $mosque->id,
                'issued_at_ms' => $issuedAt,
                'nonce' => base64_encode($nonce),
                'ct' => base64_encode($ct),
                'sig' => base64_encode(sodium_crypto_sign_detached(
                    self::signedBytes($mosque->id, $issuedAt, $nonce, $ct),
                    sodium_crypto_sign_secretkey($this->keyPair()),
                )),
            ];
        });
    }

    /**
     * Verify and open an envelope, as a phone does. Returns null for anything forged,
     * edited, or sealed for another mosque.
     *
     * @param  array<string, mixed>  $envelope
     * @return array<string, mixed>|null
     */
    public function open(Mosque $mosque, array $envelope): ?array
    {
        $nonce = base64_decode((string) ($envelope['nonce'] ?? ''), true);
        $ct = base64_decode((string) ($envelope['ct'] ?? ''), true);
        $sig = base64_decode((string) ($envelope['sig'] ?? ''), true);
        $issuedAt = (int) ($envelope['issued_at_ms'] ?? 0);
        if ((int) ($envelope['mosque_id'] ?? 0) !== $mosque->id || $nonce === false || $ct === false
            || $sig === false || strlen($sig) !== SODIUM_CRYPTO_SIGN_BYTES || strlen($ct) < 16) {
            return null;
        }
        if (! sodium_crypto_sign_verify_detached($sig, self::signedBytes($mosque->id, $issuedAt, $nonce, $ct), $this->publicKey())) {
            return null;
        }
        $zipped = openssl_decrypt(
            substr($ct, 0, -16),
            'aes-256-gcm',
            $this->keyFor($mosque),
            OPENSSL_RAW_DATA,
            $nonce,
            substr($ct, -16),
            self::additionalData($mosque->id, $issuedAt),
        );
        if ($zipped === false) {
            return null;
        }
        $plain = gzdecode($zipped);

        return $plain === false ? null : json_decode($plain, true);
    }

    private static function additionalData(int $mosqueId, int $issuedAtMs): string
    {
        return self::CONTEXT.'|v'.self::VERSION.'|'.$mosqueId.'|'.$issuedAtMs;
    }

    /** What the server signs: the context, the version, and the exact ciphertext. */
    private static function signedBytes(int $mosqueId, int $issuedAtMs, string $nonce, string $ct): string
    {
        return self::additionalData($mosqueId, $issuedAtMs).'|'.$nonce.$ct;
    }

    private function keyPair(): string
    {
        static $pairs = [];
        $appKey = (string) config('app.key');

        return $pairs[$appKey] ??= sodium_crypto_sign_seed_keypair(
            hash('sha256', $appKey.'|'.self::CONTEXT.'|ed25519-seed', true)
        );
    }
}
