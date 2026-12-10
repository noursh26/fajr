<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class UserDevice extends Model
{
    protected $fillable = [
        'user_id',
        'device_uid',
        'platform',
        'sig_alg',
        'public_key_ed25519',
        'public_key_mldsa44',
        'ble_ephemeral_seed_encrypted',
        'app_check_tier',
        'last_boot_count',
        'last_synced_at',
        'is_active',
    ];

    protected $hidden = [
        'ble_ephemeral_seed_encrypted',
    ];

    protected function casts(): array
    {
        return [
            'last_synced_at' => 'datetime',
            'is_active' => 'boolean',
        ];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
