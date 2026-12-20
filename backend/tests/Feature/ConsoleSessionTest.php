<?php

namespace Tests\Feature;

use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class ConsoleSessionTest extends TestCase
{
    use RefreshDatabase;

    public function test_reload_requires_both_factors_and_honours_logout_and_gate_rotation(): void
    {
        config(['fajr.admin_gate_key' => 'demo-gate', 'fajr.require_admin_totp' => false]);
        $admin = User::create(['name' => 'Admin', 'role' => User::ROLE_SUPER_ADMIN,
            'email' => 'admin@example.test', 'status' => 'active', 'password' => Hash::make('test-secret')]);
        $body = ['identifier' => $admin->email, 'password' => 'test-secret', 'platform' => 'web'];
        $this->postJson('/api/v1/auth/login', $body, ['X-Fajr-Console' => 'start'])->assertUnauthorized();
        $login = $this->postJson('/api/v1/auth/login', $body, [
            'X-Fajr-Console' => 'start', 'X-Fajr-Admin-Gate' => 'demo-gate',
        ])->assertOk()->assertJsonMissingPath('token');
        $cookie = $login->getCookie('fajr-console-local', false);
        $this->assertTrue($cookie->isHttpOnly());
        $this->assertSame('strict', $cookie->getSameSite());
        $headers = ['X-Fajr-Console' => $login->json('console_id')];
        $path = '/api/v1/admin/session';
        $this->getJson($path, $headers)->assertUnauthorized();
        $this->withCredentials()->withUnencryptedCookie($cookie->getName(), $cookie->getValue());
        $this->getJson($path)->assertNotFound();
        $this->getJson($path, ['X-Fajr-Console' => 'wrong'])->assertUnauthorized();
        config(['fajr.admin_gate_key' => 'rotated']);
        $this->getJson($path, $headers)->assertUnauthorized();
        config(['fajr.admin_gate_key' => 'demo-gate']);
        $this->getJson($path, $headers)->assertOk()->assertJsonPath('user.id', $admin->id);
        $this->postJson('/api/v1/auth/logout', [], $headers)->assertOk()->assertCookieExpired($cookie->getName());
        auth()->forgetGuards();
        $this->getJson($path, $headers)->assertUnauthorized();
    }
}
