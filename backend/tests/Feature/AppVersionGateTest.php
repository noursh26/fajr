<?php

namespace Tests\Feature;

use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class AppVersionGateTest extends TestCase
{
    use RefreshDatabase;

    public function test_outdated_or_unversioned_installs_are_told_to_update(): void
    {
        config(['fajr.min_app_build' => 30]);

        // Builds before this check sent no header at all.
        $this->postJson('/api/v1/auth/register', [])->assertStatus(426)->assertJsonPath('code', 'APP_UPDATE_REQUIRED');
        $this->postJson('/api/v1/auth/register', [], ['X-Fajr-App-Build' => '25'])->assertStatus(426);
    }

    public function test_current_and_dev_builds_pass_and_admin_login_is_untouched(): void
    {
        config(['fajr.min_app_build' => 30]);

        $this->postJson('/api/v1/auth/register', [], ['X-Fajr-App-Build' => '30'])->assertStatus(422);
        $this->postJson('/api/v1/auth/register', [], ['X-Fajr-App-Build' => '0'])->assertStatus(422);
        $this->postJson('/api/v1/auth/login', [])->assertStatus(422);
    }
}
