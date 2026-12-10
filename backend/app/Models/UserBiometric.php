<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class UserBiometric extends Model
{
    protected $fillable = [
        'user_id',
        'biometric_uid',
        'encrypted_centroid_aes256gcm',
        'vector_dim',
        'model_version',
        'enrolled_samples',
        'guardian_name',
        'guardian_encrypted_centroid_aes256gcm',
        'guardian_liveness_score',
        'guardian_verified_at',
        'enrolled_at',
        'expires_at',
    ];

    protected $hidden = [
        'encrypted_centroid_aes256gcm',
        'guardian_encrypted_centroid_aes256gcm',
    ];

    protected function casts(): array
    {
        return [
            'guardian_liveness_score' => 'float',
            'guardian_verified_at' => 'datetime',
            'enrolled_at' => 'datetime',
            'expires_at' => 'datetime',
        ];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
