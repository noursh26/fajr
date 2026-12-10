<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('checkins', function (Blueprint $table) {
            $table->id();
            $table->foreignId('campaign_id')->constrained('campaigns')->cascadeOnDelete();
            $table->foreignId('student_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('mosque_id')->constrained('mosques')->cascadeOnDelete();
            $table->foreignId('checked_in_mosque_id')->constrained('mosques')->cascadeOnDelete();
            $table->date('fajr_date');

            $table->string('primary_method', 32)->default('ble_mesh'); // ble_mesh|peer_qr|supervisor_direct|peer_assist|manual_override
            $table->boolean('in_main_cluster')->default(false);
            $table->unsignedSmallInteger('peer_edge_count')->default(0);
            $table->decimal('cumulative_witness_weight', 6, 4)->default(0.0000);
            $table->decimal('confidence_score', 5, 4)->default(0.0000);
            $table->string('status', 24)->default('pending_review')->index(); // approved|awaiting_quorum|provisional_approved|pending_review|disputed|rejected
            $table->string('rejection_reason')->nullable();

            $table->boolean('is_early')->default(false);
            $table->unsignedSmallInteger('points_awarded')->default(0);

            $table->decimal('gps_lat', 10, 7)->nullable();
            $table->decimal('gps_lng', 10, 7)->nullable();
            $table->decimal('gps_distance_m', 8, 2)->nullable();
            $table->timestamp('gps_utc')->nullable();
            $table->timestamp('monotonic_utc')->nullable();
            $table->decimal('bssid_overlap_score', 5, 4)->default(0.0000);
            $table->decimal('self_face_liveness_score', 5, 4)->nullable();
            $table->string('idempotency_key', 100)->nullable()->unique();
            $table->timestamp('synced_at')->nullable();
            $table->timestamps();

            $table->unique(['campaign_id', 'student_id', 'fajr_date'], 'checkins_unique_student_day');
            $table->index(['checked_in_mosque_id', 'fajr_date', 'status']);
        });

        Schema::create('checkin_witnesses', function (Blueprint $table) {
            $table->id();
            $table->foreignId('checkin_id')->constrained('checkins')->cascadeOnDelete();
            $table->foreignId('witness_user_id')->constrained('users')->cascadeOnDelete();
            $table->decimal('witness_trust_snapshot', 5, 4)->default(0.1000);
            $table->boolean('witness_is_absolute')->default(false);
            $table->boolean('witness_verified_present_today')->default(false);
            $table->boolean('has_live_face_match')->default(false);
            $table->decimal('face_similarity', 5, 4)->nullable();
            $table->string('face_probe_hash', 64)->nullable()->index();
            $table->longText('face_probe_encrypted')->nullable();
            $table->boolean('pin_verified')->default(false);
            $table->string('sig_alg', 32)->default('ed25519');
            $table->text('witness_sig_envelope')->nullable();
            $table->timestamp('captured_at_utc');
            $table->timestamps();

            $table->unique(['checkin_id', 'witness_user_id']);
        });

        Schema::create('supervisor_transparency_events', function (Blueprint $table) {
            $table->id();
            $table->foreignId('mosque_id')->constrained('mosques')->cascadeOnDelete();
            $table->date('fajr_date');
            $table->foreignId('checkin_id')->nullable()->constrained('checkins')->nullOnDelete();
            $table->foreignId('actor_user_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('student_id')->nullable()->constrained('users')->nullOnDelete();
            $table->string('action_type', 40)->index();
            $table->decimal('actor_trust_snapshot', 5, 4)->default(0.0000);
            $table->text('summary_ar');
            $table->foreignId('disputed_by')->nullable()->constrained('users')->nullOnDelete();
            $table->text('dispute_reason')->nullable();
            $table->timestamp('disputed_at')->nullable();
            $table->unsignedSmallInteger('notified_supervisors_count')->default(0);
            $table->timestamps();

            $table->index(['mosque_id', 'fajr_date']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('supervisor_transparency_events');
        Schema::dropIfExists('checkin_witnesses');
        Schema::dropIfExists('checkins');
    }
};
