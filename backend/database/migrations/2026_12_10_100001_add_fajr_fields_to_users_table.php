<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('users', function (Blueprint $table) {
            $table->string('email')->nullable()->change();
            $table->string('password')->nullable()->change();

            $table->string('role', 24)->default('student')->after('id')->index();
            $table->foreignId('mosque_id')->nullable()->after('role')->constrained('mosques')->nullOnDelete();
            $table->string('username', 64)->nullable()->unique()->after('name');
            $table->string('short_code', 12)->nullable()->after('username');
            $table->string('pin_hash')->nullable()->after('password');
            $table->string('age_group', 16)->default('middle')->after('pin_hash');
            $table->boolean('has_phone')->default(true)->after('age_group');

            // Zero-Trust Gradual Reputation + Super Admin Absolute Trust Whitelist
            $table->decimal('trust_score', 5, 4)->default(0.1000)->after('has_phone')->index();
            $table->boolean('is_absolute_trusted')->default(false)->after('trust_score')->index();
            $table->string('trust_override_reason')->nullable()->after('is_absolute_trusted');
            $table->foreignId('trust_override_by')->nullable()->after('trust_override_reason')->constrained('users')->nullOnDelete();
            $table->timestamp('trust_override_expires_at')->nullable()->after('trust_override_by');

            $table->decimal('diversity_index', 5, 4)->default(0.0000)->after('trust_override_expires_at');
            $table->timestamp('slashed_until')->nullable()->after('diversity_index');
            $table->unsignedSmallInteger('fraud_strikes')->default(0)->after('slashed_until');

            // Minors privacy & parental consent
            $table->string('guardian_phone', 32)->nullable()->after('fraud_strikes');
            $table->timestamp('parental_consent_at')->nullable()->after('guardian_phone');
            $table->string('status', 24)->default('active')->after('parental_consent_at')->index();

            $table->index(['mosque_id', 'short_code']);
        });
    }

    public function down(): void
    {
        Schema::table('users', function (Blueprint $table) {
            $table->dropForeign(['mosque_id']);
            $table->dropForeign(['trust_override_by']);
            $table->dropIndex(['mosque_id', 'short_code']);
            $table->dropColumn([
                'role',
                'mosque_id',
                'username',
                'short_code',
                'pin_hash',
                'age_group',
                'has_phone',
                'trust_score',
                'is_absolute_trusted',
                'trust_override_reason',
                'trust_override_by',
                'trust_override_expires_at',
                'diversity_index',
                'slashed_until',
                'fraud_strikes',
                'guardian_phone',
                'parental_consent_at',
                'status',
            ]);
        });
    }
};
