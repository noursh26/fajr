<?php

namespace App\Support;

use Illuminate\Support\Facades\RateLimiter;

/**
 * Per-account brute-force guard for every credential check (PIN, password, face+PIN).
 *
 * The route-level `throttle:` middleware only limits one IP; a 4-digit PIN can still be
 * walked from many IPs. This limiter is keyed by the ACCOUNT, so after MAX_ATTEMPTS wrong
 * secrets the account is locked for DECAY_SECONDS no matter where the guesses come from.
 */
final class LoginThrottle
{
    public const MAX_ATTEMPTS = 5;

    public const DECAY_SECONDS = 900;

    private static function key(int $userId): string
    {
        return 'fajr:login-fail:'.$userId;
    }

    public static function isLocked(int $userId): bool
    {
        return RateLimiter::tooManyAttempts(self::key($userId), self::MAX_ATTEMPTS);
    }

    public static function secondsLeft(int $userId): int
    {
        return RateLimiter::availableIn(self::key($userId));
    }

    public static function fail(int $userId): void
    {
        RateLimiter::hit(self::key($userId), self::DECAY_SECONDS);
    }

    public static function clear(int $userId): void
    {
        RateLimiter::clear(self::key($userId));
    }

    /** @return array{message: string, code: string, retry_after: int} */
    public static function lockedPayload(int $userId): array
    {
        $minutes = max(1, (int) ceil(self::secondsLeft($userId) / 60));

        return [
            'message' => "تم إيقاف الدخول مؤقتاً بعد عدة محاولات خاطئة. حاول بعد {$minutes} دقيقة.",
            'code' => 'ACCOUNT_TEMPORARILY_LOCKED',
            'retry_after' => self::secondsLeft($userId),
        ];
    }
}
