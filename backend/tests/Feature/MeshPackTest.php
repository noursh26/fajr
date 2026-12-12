<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Mosque;
use App\Models\User;
use App\Services\MeshPackService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

/** The sealed mosque pack phones relay to each other over Bluetooth. */
class MeshPackTest extends TestCase
{
    use RefreshDatabase;

    private Mosque $mosque;

    protected function setUp(): void
    {
        parent::setUp();
        Campaign::create([
            'name' => 'حملة', 'slug' => 'mesh', 'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5,
            'quorum_min_devices' => 3, 'checkin_window_minutes' => 30, 'status' => 'active',
        ]);
        $this->mosque = $this->mosque('مسجد');
    }

    private function mosque(string $name): Mosque
    {
        return Mosque::create([
            'name' => $name, 'city' => 'عمّان', 'country' => 'JO', 'latitude' => 31.9539, 'longitude' => 35.9106,
            'geofence_radius_m' => 100, 'timezone' => 'Asia/Amman', 'calc_method' => 'JORDAN',
            'iqamah_offset_min' => 20, 'status' => 'active',
        ]);
    }

    private function user(string $role = User::ROLE_STUDENT): User
    {
        return User::create([
            'name' => 'طالب', 'username' => 'u_'.bin2hex(random_bytes(4)), 'role' => $role,
            'mosque_id' => $this->mosque->id, 'pin_hash' => Hash::make('1234'), 'age_group' => User::AGE_HIGH,
            'short_code' => (string) random_int(1000, 9999), 'trust_score' => 0.5, 'status' => 'active',
        ]);
    }

    private function pack(User $user): array
    {
        return $this->actingAs($user, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json();
    }

    public function test_the_offline_pack_carries_a_sealed_pack_members_can_open(): void
    {
        $pack = $this->pack($this->user());
        $mesh = $pack['mesh'];
        $service = app(MeshPackService::class);

        $this->assertSame(base64_encode($service->keyFor($this->mosque)), $mesh['key']);
        $this->assertSame(base64_encode($service->publicKey()), $mesh['server_public_key']);
        $this->assertSame($this->mosque->id, $mesh['sealed']['mosque_id']);
        $this->assertStringNotContainsString('fajr_schedule_30d', json_encode($mesh['sealed']));

        $opened = $service->open($this->mosque, $mesh['sealed']);
        $this->assertSame($pack['fajr_schedule_30d'], $opened['fajr_schedule_30d']);
        $this->assertSame($this->mosque->name, $opened['mosque']['name']);
    }

    public function test_the_relayed_pack_never_carries_member_codes(): void
    {
        $this->user();
        $pack = $this->pack($this->user(User::ROLE_COORDINATOR));
        $this->assertNotNull($pack['mosque_roster'][0]['short_code']);

        $opened = app(MeshPackService::class)->open($this->mosque, $pack['mesh']['sealed']);
        $this->assertNotEmpty($opened['mosque_roster']);
        foreach ($opened['mosque_roster'] as $member) {
            $this->assertNull($member['short_code']);
        }
    }

    public function test_the_same_content_keeps_its_version_so_phones_do_not_trade_it_back(): void
    {
        $user = $this->user();
        $this->assertSame($this->pack($user)['mesh']['sealed'], $this->pack($user)['mesh']['sealed']);
    }

    public function test_a_changed_mosque_issues_a_newer_pack(): void
    {
        $user = $this->user();
        $first = $this->pack($user)['mesh']['sealed'];
        $this->travel(5)->seconds();
        $this->mosque->update(['name' => 'مسجد جديد']);

        $second = $this->pack($user->fresh())['mesh']['sealed'];
        $this->assertGreaterThan($first['issued_at_ms'], $second['issued_at_ms']);
    }

    public function test_an_edited_or_foreign_pack_does_not_open(): void
    {
        $service = app(MeshPackService::class);
        $sealed = $service->seal($this->mosque, ['a' => 1]);

        $edited = $sealed;
        $ct = base64_decode($edited['ct']);
        $ct[0] = chr(ord($ct[0]) ^ 1);
        $edited['ct'] = base64_encode($ct);
        $this->assertNull($service->open($this->mosque, $edited));

        $older = $sealed;
        $older['issued_at_ms'] += 1000;
        $this->assertNull($service->open($this->mosque, $older), 'the version is signed');

        $this->assertNull($service->open($this->mosque('مسجد آخر'), $sealed));
        $this->assertSame(['a' => 1], $service->open($this->mosque, $sealed));
    }
}
