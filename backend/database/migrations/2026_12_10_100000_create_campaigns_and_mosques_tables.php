<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('campaigns', function (Blueprint $table) {
            $table->id();
            $table->string('name');
            $table->string('slug')->unique();
            $table->date('starts_at');
            $table->date('ends_at');
            $table->unsignedSmallInteger('points_base')->default(10);
            $table->unsignedSmallInteger('points_early')->default(5);
            $table->unsignedSmallInteger('points_helper')->default(2);
            $table->unsignedTinyInteger('max_freezes_per_month')->default(2);
            $table->unsignedTinyInteger('quorum_min_devices')->default(3);
            $table->unsignedTinyInteger('checkin_window_minutes')->default(30);
            $table->string('status', 20)->default('active')->index();
            $table->timestamps();
        });

        Schema::create('mosques', function (Blueprint $table) {
            $table->id();
            $table->string('name');
            $table->string('city');
            $table->string('country')->default('JO');
            $table->decimal('latitude', 10, 7);
            $table->decimal('longitude', 10, 7);
            $table->unsignedSmallInteger('geofence_radius_m')->default(100);
            $table->string('timezone', 64)->default('Asia/Amman');
            $table->string('calc_method', 32)->default('MWL');
            $table->smallInteger('adhan_offset_min')->default(0);
            $table->smallInteger('iqamah_offset_min')->default(20);
            $table->json('bssid_hashes_json')->nullable();
            $table->text('ble_beacon_secret_encrypted')->nullable();
            $table->string('status', 20)->default('active')->index();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('mosques');
        Schema::dropIfExists('campaigns');
    }
};
