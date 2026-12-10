<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Campaign extends Model
{
    protected $fillable = [
        'name',
        'slug',
        'starts_at',
        'ends_at',
        'points_base',
        'points_early',
        'points_helper',
        'max_freezes_per_month',
        'quorum_min_devices',
        'checkin_window_minutes',
        'status',
    ];

    protected function casts(): array
    {
        return [
            'starts_at' => 'date',
            'ends_at' => 'date',
        ];
    }

    public function checkins(): HasMany
    {
        return $this->hasMany(Checkin::class);
    }

    public function streakStates(): HasMany
    {
        return $this->hasMany(StreakState::class);
    }
}
