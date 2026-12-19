<?php

namespace App\Services;

use App\Models\Mosque;
use App\Models\User;
use Carbon\CarbonImmutable;

/**
 * Offline face check for friend check-ins, without handing out members' face templates.
 *
 * The offline pack carries each enrolled member's template only after a keyed, secret
 * orthogonal transform (a signed permutation followed by two Householder reflections).
 * The transform keeps cosine similarity exactly, so the phone compares a transformed live
 * probe with a transformed template and reaches the same decision the server reaches with
 * the raw vectors. Without that day's key the transformed numbers cannot be matched with
 * any other copy of the template, and the key changes every day and for every mosque, so a
 * copy taken from one phone is useless elsewhere and expires on its own.
 *
 * Keep the generator and the transform in step with mobile/lib/core/ai/face_guard.dart.
 */
class FaceGuardService
{
    public const VERSION = 'fg1';

    /** How long a phone may use a pack offline before it must refresh it. */
    public const VALID_HOURS = 36;

    public function __construct(private readonly CryptoEnvelopeService $crypto) {}

    /** Raw 32-byte key for one mosque and one local day. */
    public function dayKey(Mosque $mosque, string $day): string
    {
        return hash_hmac('sha256', self::VERSION.'|'.$mosque->id.'|'.$day, (string) config('app.key'), true);
    }

    /**
     * The pack section for this mosque: the day key and every enrolled active member's
     * transformed template (the requester's own included, so the phone can refuse their face).
     *
     * @return array<string, mixed>
     */
    public function packFor(Mosque $mosque, int $ownerId): array
    {
        $day = CarbonImmutable::now($mosque->timezone ?: 'Asia/Amman')->toDateString();
        $key = $this->dayKey($mosque, $day);

        $members = User::query()
            ->whereKey($ownerId)->where('mosque_id', $mosque->id)
            ->where('status', 'active')
            ->with('biometric')
            ->whereHas('biometric')
            ->get(['id', 'mosque_id', 'status']);

        $templates = [];
        foreach ($members as $member) {
            $bio = $member->biometric;
            $vec = $this->crypto->decryptVector($bio->encrypted_centroid_aes256gcm);
            if ($vec === []) {
                continue;
            }
            $templates[] = [
                'id' => $member->id,
                'model_version' => $bio->model_version,
                't' => array_map(fn (float $v) => round($v, 6), $this->transform($key, array_map('floatval', $vec))),
            ];
        }

        return [
            'version' => self::VERSION,
            'day' => $day,
            'key' => base64_encode($key),
            'valid_until_utc_ms' => now()->utc()->addHours(self::VALID_HOURS)->getTimestampMs(),
            'templates' => $templates,
        ];
    }

    /**
     * Apply the keyed orthogonal transform to a vector.
     *
     * @param  list<float>  $x
     * @return list<float>
     */
    public function transform(string $key, array $x): array
    {
        $n = count($x);
        if ($n === 0) {
            return [];
        }
        $rng = $this->stream($key, $n);

        $perm = range(0, $n - 1);
        for ($i = $n - 1; $i > 0; $i--) {
            $j = $rng() % ($i + 1);
            [$perm[$i], $perm[$j]] = [$perm[$j], $perm[$i]];
        }

        $y = [];
        for ($i = 0; $i < $n; $i++) {
            $sign = ($rng() & 1) === 1 ? -1.0 : 1.0;
            $y[$i] = $sign * (float) $x[$perm[$i]];
        }

        for ($r = 0; $r < 2; $r++) {
            $v = [];
            $norm = 0.0;
            for ($i = 0; $i < $n; $i++) {
                $v[$i] = ($rng() / 4294967296.0) * 2.0 - 1.0;
                $norm += $v[$i] * $v[$i];
            }
            $norm = sqrt($norm);
            if ($norm == 0.0) {
                continue;
            }
            $dot = 0.0;
            for ($i = 0; $i < $n; $i++) {
                $v[$i] /= $norm;
                $dot += $v[$i] * $y[$i];
            }
            for ($i = 0; $i < $n; $i++) {
                $y[$i] -= 2.0 * $dot * $v[$i];
            }
        }

        return $y;
    }

    /** Deterministic uint32 stream: HMAC-SHA256(key, "n|blockIndex"), big-endian words. */
    private function stream(string $key, int $n): \Closure
    {
        $buffer = [];
        $block = 0;

        return function () use (&$buffer, &$block, $key, $n): int {
            if ($buffer === []) {
                $buffer = array_values(unpack('N8', hash_hmac('sha256', $n.'|'.$block, $key, true)));
                $block++;
            }

            return array_shift($buffer);
        };
    }
}
