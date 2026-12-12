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
        // Every step is guarded: MySQL DDL is not transactional, so a deploy that failed
        // half-way (2026-12-12) left some of these columns in place. Re-running must finish
        // the job instead of failing on "duplicate column".
        Schema::table('mosques', function (Blueprint $table) {
            if (! Schema::hasColumn('mosques', 'test_mode_started_at')) {
                $table->timestamp('test_mode_started_at')->nullable()->after('status');
            }
            if (! Schema::hasColumn('mosques', 'test_mode_until')) {
                $table->timestamp('test_mode_until')->nullable()->after('test_mode_started_at');
            }
        });

        if (! Schema::hasColumn('campaigns', 'enabled_prayers')) {
            Schema::table('campaigns', function (Blueprint $table) {
                $table->json('enabled_prayers')->nullable()->after('checkin_window_minutes');
            });
        }

        Schema::table('checkins', function (Blueprint $table) {
            if (! Schema::hasColumn('checkins', 'prayer')) {
                $table->string('prayer', 16)->default('fajr')->after('fajr_date');
            }
            if (! Schema::hasColumn('checkins', 'is_test')) {
                $table->boolean('is_test')->default(false)->after('status')->index();
            }
        });

        // Create the new unique index BEFORE dropping the old one: on MySQL the old index
        // (leading column campaign_id) backs the campaign_id foreign key, and an index that a
        // foreign key needs cannot be dropped until another index can take over (error 1553).
        if (! Schema::hasIndex('checkins', 'checkins_unique_student_day_prayer')) {
            Schema::table('checkins', function (Blueprint $table) {
                $table->unique(['campaign_id', 'student_id', 'fajr_date', 'prayer'], 'checkins_unique_student_day_prayer');
            });
        }
        if (Schema::hasIndex('checkins', 'checkins_unique_student_day')) {
            Schema::table('checkins', function (Blueprint $table) {
                $table->dropUnique('checkins_unique_student_day');
            });
        }
    }

    public function down(): void
    {
        // Same ordering rule as up(): add the old index back first, then drop the new one.
        Schema::table('checkins', function (Blueprint $table) {
            $table->unique(['campaign_id', 'student_id', 'fajr_date'], 'checkins_unique_student_day');
        });
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropUnique('checkins_unique_student_day_prayer');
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
