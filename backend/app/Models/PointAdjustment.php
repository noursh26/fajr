<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class PointAdjustment extends Model
{
    public const CATEGORIES = [
        'encouragement', // تشجيع
        'helper',        // مساعدة / إحضار صديق
        'behavior',      // سلوك (خصم)
        'competition',   // مسابقة
        'correction',    // تصحيح إداري
    ];

    protected $fillable = [
        'campaign_id',
        'student_id',
        'actor_id',
        'points',
        'category',
        'reason',
        'fajr_date',
    ];

    protected function casts(): array
    {
        return [
            'points' => 'integer',
            'fajr_date' => 'date',
        ];
    }

    public function student(): BelongsTo
    {
        return $this->belongsTo(User::class, 'student_id');
    }

    public function actor(): BelongsTo
    {
        return $this->belongsTo(User::class, 'actor_id');
    }

    public function campaign(): BelongsTo
    {
        return $this->belongsTo(Campaign::class);
    }
}
