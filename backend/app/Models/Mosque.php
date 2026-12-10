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
    ];

    protected $hidden = [
        'ble_beacon_secret_encrypted',
    ];

    protected function casts(): array
    {
        return [
            'latitude' => 'float',
            'longitude' => 'float',
            'bssid_hashes_json' => 'array',
        ];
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
