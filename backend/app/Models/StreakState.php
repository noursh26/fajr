<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class StreakState extends Model
{
    protected $fillable = [
        'student_id',
        'campaign_id',
        'current_streak',
        'longest_streak',
        'total_points',
        'checkin_points',
        'adjustment_points',
        'rule_state',
        'early_count',
        'approved_days',
        'freezes_used_month',
        'last_approved_date',
    ];

    protected function casts(): array
    {
        return [
            'last_approved_date' => 'date',
            'rule_state' => 'array',
        ];
    }

    public function student(): BelongsTo
    {
        return $this->belongsTo(User::class, 'student_id');
    }

    public function campaign(): BelongsTo
    {
        return $this->belongsTo(Campaign::class);
    }
}
