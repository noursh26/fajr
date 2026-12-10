<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class SupervisorTransparencyEvent extends Model
{
    protected $fillable = [
        'mosque_id',
        'fajr_date',
        'checkin_id',
        'actor_user_id',
        'student_id',
        'action_type',
        'actor_trust_snapshot',
        'summary_ar',
        'disputed_by',
        'dispute_reason',
        'disputed_at',
        'notified_supervisors_count',
    ];

    protected function casts(): array
    {
        return [
            'actor_trust_snapshot' => 'float',
            'disputed_at' => 'datetime',
        ];
    }

    public function mosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class);
    }

    public function checkin(): BelongsTo
    {
        return $this->belongsTo(Checkin::class);
    }

    public function actor(): BelongsTo
    {
        return $this->belongsTo(User::class, 'actor_user_id');
    }

    public function student(): BelongsTo
    {
        return $this->belongsTo(User::class, 'student_id');
    }

    public function disputer(): BelongsTo
    {
        return $this->belongsTo(User::class, 'disputed_by');
    }
}
