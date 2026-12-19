<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class BleSighting extends Model
{
    protected $fillable = [
        'campaign_id', 'is_test', 'mosque_id',
        'fajr_date',
        'observer_user_id',
        'observer_device_id',
        'observed_ephemeral_token',
        'resolved_observed_user_id',
        'rssi',
        'time_slot',
        'is_bidirectional',
        'observed_at_utc',
    ];

    protected function casts(): array
    {
        return [
            'is_bidirectional' => 'boolean',
            'observed_at_utc' => 'datetime',
        ];
    }

    public function observer(): BelongsTo
    {
        return $this->belongsTo(User::class, 'observer_user_id');
    }

    public function observed(): BelongsTo
    {
        return $this->belongsTo(User::class, 'resolved_observed_user_id');
    }
}
