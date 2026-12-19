<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasOne;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use Laravel\Sanctum\HasApiTokens;

class User extends Authenticatable
{
    use HasApiTokens, HasFactory, Notifiable;

    public const ROLE_SUPER_ADMIN = 'super_admin';

    public const ROLE_COORDINATOR = 'coordinator';

    public const ROLE_STUDENT = 'student';

    public const AGE_CHILD = 'child';

    public const AGE_MIDDLE = 'middle';

    public const AGE_HIGH = 'high';

    public const AGE_ADULT = 'adult';

    protected $fillable = [
        'role',
        'mosque_id',
        'name',
        'username',
        'short_code',
        'email',
        'password',
        'pin_hash',
        'age_group',
        'has_phone',
        'trust_score',
        'is_absolute_trusted',
        'trust_override_reason',
        'trust_override_by',
        'trust_override_expires_at',
        'trust_override_score',
        'diversity_index',
        'slashed_until',
        'fraud_strikes',
        'guardian_phone',
        'parental_consent_at',
        'status',
    ];

    /** Mirror the database defaults so freshly created models behave like stored ones. */
    protected $attributes = [
        'status' => 'active',
        'role' => self::ROLE_STUDENT,
    ];

    protected $hidden = [
        'password',
        'pin_hash',
        'remember_token',
    ];

    protected function casts(): array
    {
        return [
            'email_verified_at' => 'datetime',
            'password' => 'hashed',
            'has_phone' => 'boolean',
            'trust_score' => 'float',
            'is_absolute_trusted' => 'boolean',
            'trust_override_expires_at' => 'datetime',
            'trust_override_score' => 'float',
            'account_deleted_at' => 'datetime',
            'diversity_index' => 'float',
            'slashed_until' => 'datetime',
            'parental_consent_at' => 'datetime',
        ];
    }

    public function scopeAbsoluteNow(Builder $query): void
    {
        $query->where('is_absolute_trusted', true)->where('status', 'active')
            ->where(fn ($q) => $q->whereNull('slashed_until')->orWhere('slashed_until', '<=', now()))
            ->where(fn ($q) => $q->whereNull('trust_override_expires_at')->orWhere('trust_override_expires_at', '>', now()));
    }

    public function hasAbsoluteTrust(): bool
    {
        return $this->is_absolute_trusted && $this->status === 'active'
            && ! $this->slashed_until?->isFuture()
            && (! $this->trust_override_expires_at || $this->trust_override_expires_at->isFuture());
    }

    public function effectiveTrustScore(): float
    {
        if ($this->status !== 'active' || $this->slashed_until?->isFuture()) {
            return 0.0;
        }
        if ($this->hasAbsoluteTrust()) {
            return 1.0;
        }
        $score = $this->trust_override_expires_at?->isFuture() ? $this->trust_override_score : null;

        return max(0.0, min(1.0, (float) ($score ?? $this->trust_score)));
    }

    public function isHighTrustSupervisor(): bool
    {
        if (! in_array($this->role, [self::ROLE_COORDINATOR, self::ROLE_SUPER_ADMIN], true)) {
            return false;
        }

        return $this->effectiveTrustScore() >= 0.85;
    }

    public function mosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class);
    }

    public function trustOverrideActor(): BelongsTo
    {
        return $this->belongsTo(User::class, 'trust_override_by');
    }

    public function devices(): HasMany
    {
        return $this->hasMany(UserDevice::class);
    }

    public function activeDevice(): HasOne
    {
        return $this->hasOne(UserDevice::class)->where('is_active', true)->latestOfMany();
    }

    public function biometric(): HasOne
    {
        return $this->hasOne(UserBiometric::class);
    }

    public function checkins(): HasMany
    {
        return $this->hasMany(Checkin::class, 'student_id');
    }

    public function streakStates(): HasMany
    {
        return $this->hasMany(StreakState::class, 'student_id');
    }
}
