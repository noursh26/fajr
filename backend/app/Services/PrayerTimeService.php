<?php

namespace App\Services;

use App\Models\Mosque;
use Carbon\CarbonImmutable;
use Carbon\CarbonInterface;
use DateTime;
use DateTimeZone;
use IslamicNetwork\PrayerTimes\Method;
use IslamicNetwork\PrayerTimes\PrayerTimes;

class PrayerTimeService
{
    public const CLOCK_SYNC_GRACE_SECONDS = 30;

    /**
     * Compute Fajr adhan, iqamah, and strict check-in window for a mosque on a local date (Y-m-d).
     *
     * @return array{
     *   fajr_date: string,
     *   timezone: string,
     *   adhan_local: string,
     *   iqamah_local: string,
     *   window_closes_local: string,
     *   adhan_utc: CarbonImmutable,
     *   iqamah_utc: CarbonImmutable,
     *   window_closes_utc: CarbonImmutable
     * }
     */
    public function getFajrWindowForDate(Mosque $mosque, string $localDate, int $windowMinutes = 30): array
    {
        $tz = new DateTimeZone($mosque->timezone ?: 'Asia/Amman');
        $method = in_array($mosque->calc_method, Method::getMethodCodes(), true)
            ? $mosque->calc_method
            : Method::METHOD_MWL;

        $pt = new PrayerTimes($method);
        $dateTime = new DateTime($localDate.' 12:00:00', $tz);
        $times = $pt->getTimes(
            $dateTime,
            (float) $mosque->latitude,
            (float) $mosque->longitude,
            null,
            PrayerTimes::LATITUDE_ADJUSTMENT_METHOD_ANGLE,
            null,
            PrayerTimes::TIME_FORMAT_24H
        );

        $fajrHhMm = $times[PrayerTimes::FAJR] ?? '04:30';
        $adhanLocal = CarbonImmutable::createFromFormat('Y-m-d H:i', $localDate.' '.$fajrHhMm, $tz)
            ->addMinutes((int) $mosque->adhan_offset_min);

        $iqamahLocal = $adhanLocal->addMinutes(max(5, (int) $mosque->iqamah_offset_min));
        $windowClosesLocal = $adhanLocal->addMinutes($windowMinutes);

        return [
            'fajr_date' => $localDate,
            'timezone' => $tz->getName(),
            'adhan_local' => $adhanLocal->toIso8601String(),
            'iqamah_local' => $iqamahLocal->toIso8601String(),
            'window_closes_local' => $windowClosesLocal->toIso8601String(),
            'adhan_utc' => $adhanLocal->utc(),
            'iqamah_utc' => $iqamahLocal->utc(),
            'window_closes_utc' => $windowClosesLocal->utc(),
        ];
    }

    /**
     * Build a 30-day offline schedule pack for the Flutter app.
     *
     * @return list<array<string, mixed>>
     */
    public function getScheduleForDays(Mosque $mosque, int $days = 30, int $windowMinutes = 30): array
    {
        $tz = new DateTimeZone($mosque->timezone ?: 'Asia/Amman');
        $start = CarbonImmutable::now($tz)->startOfDay();
        $schedule = [];

        for ($i = 0; $i < $days; $i++) {
            $dateStr = $start->addDays($i)->toDateString();
            $w = $this->getFajrWindowForDate($mosque, $dateStr, $windowMinutes);
            $schedule[] = [
                'fajr_date' => $w['fajr_date'],
                'adhan_utc_ms' => $w['adhan_utc']->getTimestampMs(),
                'iqamah_utc_ms' => $w['iqamah_utc']->getTimestampMs(),
                'window_closes_utc_ms' => $w['window_closes_utc']->getTimestampMs(),
                'adhan_local' => $w['adhan_local'],
                'iqamah_local' => $w['iqamah_local'],
                'window_closes_local' => $w['window_closes_local'],
            ];
        }

        return $schedule;
    }

    /**
     * Strictly validate whether a UTC timestamp falls inside [Adhan, Adhan + 30 min].
     *
     * @return array{
     *   fajr_date: string,
     *   in_window: bool,
     *   is_early: bool,
     *   adhan_utc: CarbonImmutable,
     *   iqamah_utc: CarbonImmutable,
     *   window_closes_utc: CarbonImmutable
     * }
     */
    public function evaluateTimestamp(Mosque $mosque, CarbonInterface $utcTimestamp, int $windowMinutes = 30): array
    {
        $tz = new DateTimeZone($mosque->timezone ?: 'Asia/Amman');
        $localDate = CarbonImmutable::instance($utcTimestamp)->setTimezone($tz)->toDateString();
        $window = $this->getFajrWindowForDate($mosque, $localDate, $windowMinutes);

        $ts = CarbonImmutable::instance($utcTimestamp)->utc();
        $openWithGrace = $window['adhan_utc']->subSeconds(self::CLOCK_SYNC_GRACE_SECONDS);
        $closeWithGrace = $window['window_closes_utc']->addSeconds(self::CLOCK_SYNC_GRACE_SECONDS);

        $inWindow = $ts->greaterThanOrEqualTo($openWithGrace) && $ts->lessThanOrEqualTo($closeWithGrace);
        $isEarly = $inWindow && $ts->lessThanOrEqualTo($window['iqamah_utc']);

        return [
            'fajr_date' => $localDate,
            'in_window' => $inWindow,
            'is_early' => $isEarly,
            'adhan_utc' => $window['adhan_utc'],
            'iqamah_utc' => $window['iqamah_utc'],
            'window_closes_utc' => $window['window_closes_utc'],
        ];
    }

    /**
     * Calculate geodesic distance in meters using the Haversine formula.
     */
    public function distanceMeters(float $lat1, float $lng1, float $lat2, float $lng2): float
    {
        $earthRadius = 6371000.0;
        $dLat = deg2rad($lat2 - $lat1);
        $dLng = deg2rad($lng2 - $lng1);

        $a = sin($dLat / 2) * sin($dLat / 2)
            + cos(deg2rad($lat1)) * cos(deg2rad($lat2))
            * sin($dLng / 2) * sin($dLng / 2);

        $c = 2 * atan2(sqrt($a), sqrt(1 - $a));

        return round($earthRadius * $c, 2);
    }
}
