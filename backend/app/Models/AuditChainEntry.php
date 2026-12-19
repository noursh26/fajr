<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class AuditChainEntry extends Model
{
    public $timestamps = false;

    protected $table = 'audit_chain';

    protected $fillable = [
        'actor_id',
        'mosque_id',
        'action',
        'subject_type',
        'subject_id',
        'format_version', 'identity_snapshot', 'payload_json',
        'prev_hash_sha3',
        'entry_hash_sha3',
        'pqc_alg',
        'pqc_signature_b64',
        'ip_address',
        'created_at',
    ];

    protected function casts(): array
    {
        return [
            'format_version' => 'integer', 'identity_snapshot' => 'array', 'payload_json' => 'array',
            'created_at' => 'datetime',
        ];
    }

    public function actor(): BelongsTo
    {
        return $this->belongsTo(User::class, 'actor_id');
    }

    public function mosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class);
    }
}
