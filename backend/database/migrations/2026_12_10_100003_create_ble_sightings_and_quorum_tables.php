<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('ble_sightings', function (Blueprint $table) {
            $table->id();
            $table->foreignId('mosque_id')->constrained('mosques')->cascadeOnDelete();
            $table->date('fajr_date');
            $table->foreignId('observer_user_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('observer_device_id')->nullable()->constrained('user_devices')->nullOnDelete();
            $table->string('observed_ephemeral_token', 64);
            $table->foreignId('resolved_observed_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->smallInteger('rssi')->default(-75);
            $table->unsignedBigInteger('time_slot');
            $table->boolean('is_bidirectional')->default(false)->index();
            $table->timestamp('observed_at_utc');
            $table->timestamps();

            $table->index(['mosque_id', 'fajr_date']);
            $table->index(['mosque_id', 'fajr_date', 'observer_user_id', 'resolved_observed_user_id'], 'ble_sightings_pair_idx');
        });

        Schema::create('mosque_quorum_runs', function (Blueprint $table) {
            $table->id();
            $table->foreignId('mosque_id')->constrained('mosques')->cascadeOnDelete();
            $table->date('fajr_date');
            $table->unsignedInteger('main_cluster_size')->default(0);
            $table->json('main_cluster_user_ids')->nullable();
            $table->decimal('cumulative_trust', 8, 4)->default(0.0000);
            $table->boolean('has_absolute_anchor')->default(false);
            $table->unsignedInteger('sybil_islands_rejected')->default(0);
            $table->json('sybil_details_json')->nullable();
            $table->string('status', 24)->default('pending'); // valid|cold_start_valid|insufficient|pending
            $table->timestamp('computed_at')->nullable();
            $table->timestamps();

            $table->unique(['mosque_id', 'fajr_date']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('mosque_quorum_runs');
        Schema::dropIfExists('ble_sightings');
    }
};
