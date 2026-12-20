<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Checkin extends Model
{
    public const STATUS_APPROVED = 'approved';

    public const STATUS_AWAITING_QUORUM = 'awaiting_quorum';

    public const STATUS_PROVISIONAL = 'provisional_approved';

    public const STATUS_PENDING_REVIEW = 'pending_review';

    public const STATUS_DISPUTED = 'disputed';

    public const STATUS_REJECTED = 'rejected';

    protected $fillable = [
        'campaign_id',
        'student_id',
        'mosque_id',
        'checked_in_mosque_id',
        'fajr_date',
        'prayer',
        'is_test',
        'location_verified',
        'trust_credited_at',
        'primary_method',
        'in_main_cluster',
        'peer_edge_count',
        'cumulative_witness_weight',
        'confidence_score',
        'status',
        'rejection_reason',
        'is_early',
        'points_awarded',
        'points_breakdown',
        'gps_lat',
        'gps_lng',
        'gps_distance_m',
        'gps_utc',
        'monotonic_utc',
        'bssid_overlap_score',
        'self_face_liveness_score',
        'idempotency_key',
        'synced_at',
    ];

    protected function casts(): array
    {
        return [
            'in_main_cluster' => 'boolean',
            'cumulative_witness_weight' => 'float',
            'confidence_score' => 'float',
            'is_early' => 'boolean',
            'is_test' => 'boolean',
            'location_verified' => 'boolean',
            'trust_credited_at' => 'datetime',
            'points_breakdown' => 'array',
            'gps_lat' => 'float',
            'gps_lng' => 'float',
            'gps_distance_m' => 'float',
            'gps_utc' => 'datetime',
            'monotonic_utc' => 'datetime',
            'bssid_overlap_score' => 'float',
            'self_face_liveness_score' => 'float',
            'synced_at' => 'datetime',
        ];
    }

    public function campaign(): BelongsTo
    {
        return $this->belongsTo(Campaign::class);
    }

    public function student(): BelongsTo
    {
        return $this->belongsTo(User::class, 'student_id');
    }

    public function mosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class);
    }

    public function checkedInMosque(): BelongsTo
    {
        return $this->belongsTo(Mosque::class, 'checked_in_mosque_id');
    }

    public function witnesses(): HasMany
    {
        return $this->hasMany(CheckinWitness::class);
    }
}
