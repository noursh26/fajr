<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class PointRule extends Model
{
    public const KIND_COMPLETION = 'completion';
    public const KIND_EARLY_BONUS = 'early_bonus';
    public const KIND_STREAK_BONUS = 'streak_bonus';
    public const KIND_ESCALATING = 'escalating';

    public const KINDS = [
        self::KIND_COMPLETION,
        self::KIND_EARLY_BONUS,
        self::KIND_STREAK_BONUS,
        self::KIND_ESCALATING,
    ];

    protected $fillable = [
        'campaign_id',
        'name',
        'kind',
        'config',
        'is_active',
        'sort_order',
        'effective_from',
        'effective_until',
    ];

    protected function casts(): array
    {
        return [
            'config' => 'array',
            'is_active' => 'boolean',
            'effective_from' => 'date',
            'effective_until' => 'date',
        ];
    }

    public function campaign(): BelongsTo
    {
        return $this->belongsTo(Campaign::class);
    }
}
