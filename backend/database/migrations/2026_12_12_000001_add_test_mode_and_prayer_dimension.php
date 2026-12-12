<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * 1. Test mode: a mosque can open a temporary "practice" window right now, so the whole
 *    check-in flow can be tried without waiting for the real Fajr. Everything recorded during
 *    it is flagged `is_test` and can be wiped in one action.
 * 2. Prayer dimension: every check-in names the prayer it belongs to (`fajr` today). The
 *    uniqueness rule becomes one check-in per student, per day, per prayer, so other prayers
 *    can be enabled later without another schema change.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('mosques', function (Blueprint $table) {
            $table->timestamp('test_mode_started_at')->nullable()->after('status');
            $table->timestamp('test_mode_until')->nullable()->after('test_mode_started_at');
        });

        Schema::table('campaigns', function (Blueprint $table) {
            $table->json('enabled_prayers')->nullable()->after('checkin_window_minutes');
        });

        Schema::table('checkins', function (Blueprint $table) {
            $table->string('prayer', 16)->default('fajr')->after('fajr_date');
            $table->boolean('is_test')->default(false)->after('status')->index();
        });

        Schema::table('checkins', function (Blueprint $table) {
            $table->dropUnique('checkins_unique_student_day');
            $table->unique(['campaign_id', 'student_id', 'fajr_date', 'prayer'], 'checkins_unique_student_day_prayer');
        });
    }

    public function down(): void
    {
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropUnique('checkins_unique_student_day_prayer');
            $table->unique(['campaign_id', 'student_id', 'fajr_date'], 'checkins_unique_student_day');
        });
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropIndex(['is_test']);
            $table->dropColumn(['prayer', 'is_test']);
        });
        Schema::table('campaigns', function (Blueprint $table) {
            $table->dropColumn('enabled_prayers');
        });
        Schema::table('mosques', function (Blueprint $table) {
            $table->dropColumn(['test_mode_started_at', 'test_mode_until']);
        });
    }
};
