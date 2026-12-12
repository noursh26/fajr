<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Mosque extends Model
{
    protected $fillable = [
        'name',
        'city',
        'country',
        'latitude',
        'longitude',
        'geofence_radius_m',
        'timezone',
        'calc_method',
        'adhan_offset_min',
        'iqamah_offset_min',
        'bssid_hashes_json',
        'ble_beacon_secret_encrypted',
        'status',
        'test_mode_started_at',
        'test_mode_until',
    ];

    protected $hidden = [
        'ble_beacon_secret_encrypted',
    ];

    protected $appends = ['test_mode_active'];

    public function getTestModeActiveAttribute(): bool
    {
        return $this->isTestModeActive();
    }

    protected function casts(): array
    {
        return [
            'latitude' => 'float',
            'longitude' => 'float',
            'bssid_hashes_json' => 'array',
            'test_mode_started_at' => 'datetime',
            'test_mode_until' => 'datetime',
        ];
    }

    /** True while an admin-opened practice window is running for this mosque. */
    public function isTestModeActive(?\DateTimeInterface $at = null): bool
    {
        if (! $this->test_mode_started_at || ! $this->test_mode_until) {
            return false;
        }
        $at = $at ? \Carbon\CarbonImmutable::instance($at) : \Carbon\CarbonImmutable::now();

        return $at->betweenIncluded($this->test_mode_started_at, $this->test_mode_until);
    }

    public function users(): HasMany
    {
        return $this->hasMany(User::class);
    }

    public function checkins(): HasMany
    {
        return $this->hasMany(Checkin::class, 'checked_in_mosque_id');
    }

    public function quorumRuns(): HasMany
    {
        return $this->hasMany(MosqueQuorumRun::class);
    }

    public function transparencyEvents(): HasMany
    {
        return $this->hasMany(SupervisorTransparencyEvent::class);
    }
}
