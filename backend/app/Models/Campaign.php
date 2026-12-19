<?php

namespace App\Models;

use App\Services\PrayerTimeService;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Campaign extends Model
{
    protected $attributes = ['checkin_window_minutes' => 45];

    public function covers(string $day): bool
    {
        return $this->starts_at->toDateString() <= $day && $this->ends_at->toDateString() >= $day;
    }

    protected $fillable = [
        'name',
        'slug',
        'starts_at',
        'ends_at',
        'points_base',
        'points_early',
        'points_helper',
        'daily_points_cap',
        'max_freezes_per_month',
        'quorum_min_devices',
        'checkin_window_minutes',
        'enabled_prayers',
        'status',
    ];

    protected function casts(): array
    {
        return [
            'starts_at' => 'date',
            'ends_at' => 'date',
            'enabled_prayers' => 'array',
        ];
    }

    /** Prayers tracked by this campaign. Only Fajr is enabled until a campaign opts in to more. */
    public function prayers(): array
    {
        $list = array_values(array_intersect(PrayerTimeService::PRAYERS, (array) ($this->enabled_prayers ?? [])));

        return $list ?: [PrayerTimeService::FAJR];
    }

    public function checkins(): HasMany
    {
        return $this->hasMany(Checkin::class);
    }

    public function streakStates(): HasMany
    {
        return $this->hasMany(StreakState::class);
    }

    public function pointRules(): HasMany
    {
        return $this->hasMany(PointRule::class)->orderBy('sort_order')->orderBy('id');
    }

    public function pointAdjustments(): HasMany
    {
        return $this->hasMany(PointAdjustment::class);
    }
}
