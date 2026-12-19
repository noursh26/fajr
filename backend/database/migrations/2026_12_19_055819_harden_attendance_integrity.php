<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('decision_locks', function (Blueprint $table) {
            $table->string('scope', 40)->primary();
        });
        DB::table('decision_locks')->insert([['scope' => 'admin'], ['scope' => 'audit']]);
        Schema::create('operation_receipts', function (Blueprint $table) {
            $table->string('operation', 64)->primary();
            $table->foreignId('actor_id')->constrained('users')->cascadeOnDelete();
            $table->string('fingerprint', 64);
            $table->json('result');
            $table->timestamp('created_at');
        });
        Schema::table('ble_sightings', function (Blueprint $t) {
            $t->unsignedBigInteger('campaign_id')->nullable();
            $t->boolean('is_test')->default(false);
            $t->index(['campaign_id', 'mosque_id', 'fajr_date', 'is_test'], 'ble_window');
        });
        Schema::table('checkins', function (Blueprint $table) {
            $table->unique(['campaign_id', 'student_id', 'fajr_date', 'prayer', 'is_test'], 'attendance_per_mode');
            $table->boolean('location_verified')->default(false);
        });
        Schema::table('checkins', fn (Blueprint $t) => $t->dropUnique('checkins_unique_student_day_prayer'));
        Schema::table('campaigns', fn (Blueprint $t) => $t->unsignedTinyInteger('checkin_window_minutes')->default(45)->change());
        DB::table('campaigns')->whereIn('status', ['active', 'draft'])->where('checkin_window_minutes', 30)->update(['checkin_window_minutes' => 45]);
        Schema::table('audit_chain', function (Blueprint $table) {
            $table->unsignedTinyInteger('format_version')->default(1);
            $table->json('identity_snapshot')->nullable();
        });
        Schema::table('users', function (Blueprint $table) {
            $table->decimal('trust_override_score', 5, 4)->nullable();
            $table->timestamp('account_deleted_at')->nullable();
        });
        // Legacy absolute grants overwrote the earned score. Never let a temporary
        // grant silently become permanent. Preserve its value only for the grant.
        DB::table('users')->whereNotNull('trust_override_expires_at')->orderBy('id')->chunkById(100, function ($users) {
            foreach ($users as $user) {
                $entry = DB::table('audit_chain')->where('subject_type', 'user')->where('subject_id', $user->id)
                    ->whereIn('action', ['absolute_trust_toggle', 'manual_trust_boost'])->latest('id')->first();
                $before = json_decode($entry->payload_json ?? '{}', true)['before']['trust_score'] ?? null;
                $baseline = $before ?? ($user->is_absolute_trusted && (float) $user->trust_score === 1.0 ? 0.1 : $user->trust_score);
                DB::table('users')->where('id', $user->id)->update(['trust_override_score' => $user->trust_score, 'trust_score' => $baseline]);
            }
        });
        DB::table('checkins')->where('is_test', true)->update(['points_awarded' => 0, 'points_breakdown' => null]);
    }

    public function down(): void
    {
        if (DB::table('checkins')->select('campaign_id')->groupBy('campaign_id', 'student_id', 'fajr_date', 'prayer')->havingRaw('COUNT(*) > 1')->exists()) {
            throw new RuntimeException('Archive and clear practice records before restoring the old unique index.');
        }
        Schema::table('checkins', fn (Blueprint $t) => $t->unique(['campaign_id', 'student_id', 'fajr_date', 'prayer'], 'checkins_unique_student_day_prayer'));
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropUnique('attendance_per_mode');
            $table->dropColumn('location_verified');
        });
        Schema::table('campaigns', fn (Blueprint $t) => $t->unsignedTinyInteger('checkin_window_minutes')->default(30)->change());
        Schema::table('users', fn (Blueprint $t) => $t->dropColumn(['trust_override_score', 'account_deleted_at']));
        Schema::table('audit_chain', fn (Blueprint $t) => $t->dropColumn(['format_version', 'identity_snapshot']));
        Schema::table('ble_sightings', function (Blueprint $t) {
            $t->dropIndex('ble_window');
            $t->dropColumn(['campaign_id', 'is_test']);
        });
        Schema::dropIfExists('operation_receipts');
        Schema::dropIfExists('decision_locks');
    }
};
