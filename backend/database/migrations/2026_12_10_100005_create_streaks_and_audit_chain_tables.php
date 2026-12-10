<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('streak_states', function (Blueprint $table) {
            $table->id();
            $table->foreignId('student_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('campaign_id')->constrained('campaigns')->cascadeOnDelete();
            $table->unsignedSmallInteger('current_streak')->default(0);
            $table->unsignedSmallInteger('longest_streak')->default(0);
            $table->unsignedInteger('total_points')->default(0);
            $table->unsignedSmallInteger('early_count')->default(0);
            $table->unsignedSmallInteger('approved_days')->default(0);
            $table->unsignedTinyInteger('freezes_used_month')->default(0);
            $table->date('last_approved_date')->nullable();
            $table->timestamps();

            $table->unique(['student_id', 'campaign_id']);
            $table->index(['campaign_id', 'total_points']);
        });

        Schema::create('streak_freezes', function (Blueprint $table) {
            $table->id();
            $table->foreignId('student_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('campaign_id')->constrained('campaigns')->cascadeOnDelete();
            $table->date('fajr_date');
            $table->string('reason');
            $table->string('status', 20)->default('pending')->index(); // pending|approved|rejected
            $table->foreignId('reviewed_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('reviewed_at')->nullable();
            $table->timestamps();

            $table->unique(['student_id', 'campaign_id', 'fajr_date']);
        });

        Schema::create('audit_chain', function (Blueprint $table) {
            $table->id();
            $table->foreignId('actor_id')->nullable()->constrained('users')->nullOnDelete();
            $table->foreignId('mosque_id')->nullable()->constrained('mosques')->nullOnDelete();
            $table->string('action', 64)->index();
            $table->string('subject_type', 64)->nullable();
            $table->unsignedBigInteger('subject_id')->nullable();
            $table->json('payload_json');
            $table->string('prev_hash_sha3', 64);
            $table->string('entry_hash_sha3', 64)->unique();
            $table->string('pqc_alg', 32)->default('ML-DSA-65');
            $table->longText('pqc_signature_b64')->nullable();
            $table->string('ip_address', 45)->nullable();
            $table->timestamp('created_at')->useCurrent();

            $table->index(['mosque_id', 'created_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('audit_chain');
        Schema::dropIfExists('streak_freezes');
        Schema::dropIfExists('streak_states');
    }
};
