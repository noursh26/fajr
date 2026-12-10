<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Configurable points system (inspired by the Al-Mustafa student program):
 * - `point_rules`: ordered, versionable rules per campaign (fixed, early bonus, streak bonus, escalating).
 * - `point_adjustments`: manual awards / deductions by supervisors and admins, always with a reason.
 * - Per-check-in breakdown + per-student rule state so the student can see exactly why they earned what they earned.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('point_rules', function (Blueprint $table) {
            $table->id();
            $table->foreignId('campaign_id')->constrained('campaigns')->cascadeOnDelete();
            $table->string('name', 80);
            $table->string('kind', 24); // completion | early_bonus | streak_bonus | escalating
            $table->json('config');
            $table->boolean('is_active')->default(true);
            $table->unsignedSmallInteger('sort_order')->default(0);
            $table->date('effective_from')->nullable();
            $table->date('effective_until')->nullable();
            $table->timestamps();

            $table->index(['campaign_id', 'sort_order']);
        });

        Schema::create('point_adjustments', function (Blueprint $table) {
            $table->id();
            $table->foreignId('campaign_id')->constrained('campaigns')->cascadeOnDelete();
            $table->foreignId('student_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('actor_id')->nullable()->constrained('users')->nullOnDelete();
            $table->integer('points');
            $table->string('category', 32)->default('encouragement');
            $table->string('reason', 255);
            $table->date('fajr_date')->nullable();
            $table->timestamps();

            $table->index(['campaign_id', 'student_id']);
        });

        Schema::table('campaigns', function (Blueprint $table) {
            $table->unsignedSmallInteger('daily_points_cap')->nullable()->after('points_helper');
        });

        Schema::table('checkins', function (Blueprint $table) {
            $table->json('points_breakdown')->nullable()->after('points_awarded');
        });

        Schema::table('streak_states', function (Blueprint $table) {
            $table->integer('checkin_points')->default(0)->after('total_points');
            $table->integer('adjustment_points')->default(0)->after('checkin_points');
            $table->json('rule_state')->nullable()->after('last_approved_date');
        });
    }

    public function down(): void
    {
        Schema::table('streak_states', function (Blueprint $table) {
            $table->dropColumn(['checkin_points', 'adjustment_points', 'rule_state']);
        });
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropColumn('points_breakdown');
        });
        Schema::table('campaigns', function (Blueprint $table) {
            $table->dropColumn('daily_points_cap');
        });
        Schema::dropIfExists('point_adjustments');
        Schema::dropIfExists('point_rules');
    }
};
