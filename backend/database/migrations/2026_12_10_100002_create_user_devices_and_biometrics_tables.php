<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('user_devices', function (Blueprint $table) {
            $table->id();
            $table->foreignId('user_id')->constrained('users')->cascadeOnDelete();
            $table->string('device_uid', 128)->unique();
            $table->string('platform', 20)->default('android');
            $table->string('sig_alg', 32)->default('ed25519'); // ed25519 | ed25519+ml-dsa-44
            $table->text('public_key_ed25519');
            $table->longText('public_key_mldsa44')->nullable();
            $table->text('ble_ephemeral_seed_encrypted');
            $table->string('app_check_tier', 20)->default('unverified');
            $table->unsignedBigInteger('last_boot_count')->nullable();
            $table->timestamp('last_synced_at')->nullable();
            $table->boolean('is_active')->default(true)->index();
            $table->timestamps();

            $table->index(['user_id', 'is_active']);
        });

        Schema::create('user_biometrics', function (Blueprint $table) {
            $table->id();
            $table->foreignId('user_id')->unique()->constrained('users')->cascadeOnDelete();
            $table->longText('encrypted_centroid_aes256gcm');
            $table->unsignedSmallInteger('vector_dim')->default(192);
            $table->string('model_version', 48)->default('edgeface_xxs_v1');
            $table->unsignedTinyInteger('enrolled_samples')->default(3);
            $table->timestamp('enrolled_at');
            $table->timestamp('expires_at');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('user_biometrics');
        Schema::dropIfExists('user_devices');
    }
};
