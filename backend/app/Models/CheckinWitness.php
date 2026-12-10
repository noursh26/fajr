<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class CheckinWitness extends Model
{
    protected $fillable = [
        'checkin_id',
        'witness_user_id',
        'witness_trust_snapshot',
        'witness_is_absolute',
        'witness_verified_present_today',
        'has_live_face_match',
        'face_similarity',
        'face_probe_hash',
        'face_probe_encrypted',
        'pin_verified',
        'sig_alg',
        'witness_sig_envelope',
        'captured_at_utc',
    ];

    protected $hidden = [
        'face_probe_encrypted',
    ];

    protected function casts(): array
    {
        return [
            'witness_trust_snapshot' => 'float',
            'witness_is_absolute' => 'boolean',
            'witness_verified_present_today' => 'boolean',
            'has_live_face_match' => 'boolean',
            'face_similarity' => 'float',
            'pin_verified' => 'boolean',
            'captured_at_utc' => 'datetime',
        ];
    }

    public function checkin(): BelongsTo
    {
        return $this->belongsTo(Checkin::class);
    }

    public function witness(): BelongsTo
    {
        return $this->belongsTo(User::class, 'witness_user_id');
    }
}
