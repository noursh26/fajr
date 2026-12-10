<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Device-bound passkeys: an Ed25519 key generated on the phone, unlocked only by the
 * phone's own biometrics / screen lock, used for one-tap sign-in (challenge → signature).
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('user_passkeys', function (Blueprint $table) {
            $table->id();
            $table->foreignId('user_id')->constrained('users')->cascadeOnDelete();
            $table->string('credential_id', 64)->unique();
            $table->string('public_key_ed25519', 128);
            $table->string('device_uid', 128)->nullable();
            $table->string('label', 80)->nullable();
            $table->timestamp('last_used_at')->nullable();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('user_passkeys');
    }
};
