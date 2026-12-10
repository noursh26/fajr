<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class UserPasskey extends Model
{
    protected $fillable = [
        'user_id',
        'credential_id',
        'public_key_ed25519',
        'device_uid',
        'label',
        'last_used_at',
    ];

    protected $hidden = ['public_key_ed25519'];

    protected function casts(): array
    {
        return [
            'last_used_at' => 'datetime',
        ];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
