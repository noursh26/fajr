<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class UserBiometric extends Model
{
    protected $fillable = [
        'user_id',
        'encrypted_centroid_aes256gcm',
        'vector_dim',
        'model_version',
        'enrolled_samples',
        'enrolled_at',
        'expires_at',
    ];

    protected $hidden = [
        'encrypted_centroid_aes256gcm',
    ];

    protected function casts(): array
    {
        return [
            'enrolled_at' => 'datetime',
            'expires_at' => 'datetime',
        ];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
