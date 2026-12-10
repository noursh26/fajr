<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('user_biometrics', function (Blueprint $table) {
            $table->uuid('biometric_uid')->nullable()->unique()->after('user_id');
            $table->string('guardian_name', 120)->nullable()->after('enrolled_samples');
            $table->longText('guardian_encrypted_centroid_aes256gcm')->nullable()->after('guardian_name');
            $table->decimal('guardian_liveness_score', 4, 3)->nullable()->after('guardian_encrypted_centroid_aes256gcm');
            $table->timestamp('guardian_verified_at')->nullable()->after('guardian_liveness_score');
        });

        // Backfill deterministic UUID biometric identifiers for any pre-existing records
        $rows = DB::table('user_biometrics')->whereNull('biometric_uid')->get(['id']);
        foreach ($rows as $row) {
            DB::table('user_biometrics')
                ->where('id', $row->id)
                ->update(['biometric_uid' => (string) Str::uuid()]);
        }
    }

    public function down(): void
    {
        Schema::table('user_biometrics', function (Blueprint $table) {
            $table->dropUnique(['biometric_uid']);
            $table->dropColumn([
                'biometric_uid',
                'guardian_name',
                'guardian_encrypted_centroid_aes256gcm',
                'guardian_liveness_score',
                'guardian_verified_at',
            ]);
        });
    }
};
