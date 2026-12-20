<?php

namespace App\Services;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\User;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\Crypt;

class AttendancePolicy
{
    /**
     * Worst GPS accuracy (metres) accepted as proof on its own, for a mosque fence radius.
     * Indoor reception in a prayer hall is rarely better than ~60 m. Mirrors the
     * Flutter MosqueFence.maxAccuracyM.
     */
    public static function maxGpsAccuracy(int $radiusM): int
    {
        return max(65, min(120, $radiusM));
    }

    /** A transferable schedule grant contains no account data. The device signs it with each capture. */
    public static function issue(Campaign $campaign, Mosque $mosque, array $window): string
    {
        $json = json_encode([
            'purpose' => 'attendance-v1', 'campaign' => $campaign->id, 'mosque' => $mosque->id,
            'day' => $window['fajr_date'], 'test' => $window['is_test'],
            'open' => $window['adhan_utc_ms'], 'early' => $window['iqamah_utc_ms'], 'close' => $window['window_closes_utc_ms'],
            'lat' => (float) $mosque->latitude, 'lng' => (float) $mosque->longitude, 'radius' => (int) $mosque->geofence_radius_m,
        ], JSON_THROW_ON_ERROR);

        return base64_encode($json).'.'.hash_hmac('sha256', 'attendance-v1:'.$json, Crypt::getKey());
    }

    public static function resolve(?string $ticket, Mosque $mosque): ?array
    {
        if (! $ticket) {
            return null;
        }
        try {
            [$body,$signature] = array_pad(explode('.', $ticket, 2), 2, '');
            $json = base64_decode($body, true);
            abort_unless(is_string($json) && hash_equals(hash_hmac('sha256', 'attendance-v1:'.$json, Crypt::getKey()), $signature), 422, 'تعذّر التحقق من مصدر جدول الصلاة.');
            $grant = json_decode($json, true, flags: JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            abort(422, 'تعذّر التحقق من مصدر جدول الصلاة.');
        }
        abort_unless(($grant['purpose'] ?? null) === 'attendance-v1' && $grant['mosque'] === $mosque->id, 422, 'جدول مسجد مختلف.');

        return $grant;
    }

    /** The signed capture, never the upload time, determines the applicable window. */
    public static function evaluate(?array $grant, Mosque $mosque, Campaign $campaign, CarbonImmutable $capture): array
    {
        if (! $grant) {
            $window = app(PrayerTimeService::class)->evaluateTimestamp($mosque, $capture, (int) $campaign->checkin_window_minutes);
            $window['in_window'] = $window['in_window'] && $campaign->covers($window['fajr_date']) && in_array('fajr', $campaign->prayers(), true);

            return $window;
        }
        $ms = $capture->getTimestampMs();

        return ['fajr_date' => $grant['day'], 'prayer' => 'fajr', 'is_test' => $grant['test'],
            'in_window' => $ms >= $grant['open'] && $ms <= $grant['close'], 'is_early' => $ms <= $grant['early']];
    }

    public static function present(User $actor, int $mosqueId, int $campaignId, string $day, string $prayer, bool $test, ?CarbonImmutable $at = null): bool
    {
        if ($actor->status !== 'active' || $actor->mosque_id !== $mosqueId) {
            return false;
        }

        return Checkin::where('student_id', $actor->id)->where('campaign_id', $campaignId)
            ->where('checked_in_mosque_id', $mosqueId)->where('fajr_date', $day)
            ->where('prayer', $prayer)->where('is_test', $test)
            ->where('status', Checkin::STATUS_APPROVED)
            ->whereIn('primary_method', ['gps_only', 'ble_mesh', 'peer_qr'])
            ->when($at, fn ($q) => $q->where('monotonic_utc','<=',$at))
            ->exists();
    }
}
