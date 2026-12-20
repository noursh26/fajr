<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    /**
     * A check-in approved by location alone can be corroborated by peers later:
     * this marks whether its one-time trust growth has already been granted.
     */
    public function up(): void
    {
        Schema::table('checkins', function (Blueprint $table) {
            $table->timestamp('trust_credited_at')->nullable();
        });
    }

    public function down(): void
    {
        Schema::table('checkins', function (Blueprint $table) {
            $table->dropColumn('trust_credited_at');
        });
    }
};
