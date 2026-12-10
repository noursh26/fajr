<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class MosqueQuorumRun extends Model
{
    protected $fillable = [
        'mosque_id',
        'fajr_date',
        'main_cluster_size',
        'main_cluster_user_ids',
        'cumulative_trust',
        'has_absolute_anchor',
        'sybil_islands_rejected',
        'sybil_details_json',
        'status',
        'computed_at',
    ];

    protected function casts(): array
    {
        return [
            'main_cluster_user_ids' => 'array',
            'cumulative_trust' => 'float',
            'has_absolute_anchor' => 'boolean',
            'sybil_details_json' => 'array',
            'computed_at' => 'datetime',
        ];
    }

    public function mosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class);
    }
}
