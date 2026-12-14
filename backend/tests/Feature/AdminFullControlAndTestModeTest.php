<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\StreakState;
use App\Models\User;
use App\Services\PrayerTimeService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class AdminFullControlAndTestModeTest extends TestCase
{
    use RefreshDatabase;

    private Campaign $campaign;

    private Mosque $mosque;

    private User $admin;

    protected function setUp(): void
    {
        parent::setUp();
        $this->campaign = Campaign::create([
            'name' => 'حملة الاختبار',
            'slug' => 'full-control',
            'starts_at' => now()->subDays(10)->toDateString(),
            'ends_at' => now()->addDays(20)->toDateString(),
            'points_base' => 10,
            'points_early' => 5,
            'status' => 'active',
        ]);
        $this->mosque = Mosque::create(['name' => 'مسجد النور', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91]);
        $this->admin = User::create([
            'name' => 'المدير', 'role' => User::ROLE_SUPER_ADMIN, 'email' => 'boss@example.test',
            'password' => 'AdminPass-123456', 'is_absolute_trusted' => true, 'trust_score' => 1.0,
        ]);
    }

    private function student(string $name, ?Mosque $mosque = null, array $extra = []): User
    {
        return User::create(array_merge([
            'name' => $name, 'role' => User::ROLE_STUDENT, 'mosque_id' => ($mosque ?? $this->mosque)->id,
            'username' => strtolower(str_replace(' ', '', 's'.uniqid())), 'pin_hash' => Hash::make('1234'),
        ], $extra));
    }

    private function approvedCheckin(User $student, Mosque $mosque, string $date, bool $test = false): Checkin
    {
        return Checkin::create([
            'campaign_id' => $this->campaign->id, 'student_id' => $student->id, 'mosque_id' => $mosque->id,
            'checked_in_mosque_id' => $mosque->id, 'fajr_date' => $date, 'status' => Checkin::STATUS_APPROVED,
            'is_test' => $test,
        ]);
    }

    public function test_mosque_with_students_can_be_deleted_by_moving_members_and_history(): void
    {
        $target = Mosque::create(['name' => 'مسجد الهدى', 'city' => 'عمّان', 'latitude' => 31.96, 'longitude' => 35.92]);
        $s = $this->student('طالب ينتقل');
        $this->approvedCheckin($s, $this->mosque, now()->subDay()->toDateString());

        $this->actingAs($this->admin, 'sanctum')->getJson("/api/v1/admin/mosques/{$this->mosque->id}/impact")
            ->assertOk()->assertJsonPath('students', 1)->assertJsonPath('checkins', 1);

        // Wrong confirmation name is refused.
        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/mosques/{$this->mosque->id}", [
            'members' => 'move', 'target_mosque_id' => $target->id, 'confirm_name' => 'اسم خطأ',
        ])->assertStatus(422);

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/mosques/{$this->mosque->id}", [
            'members' => 'move', 'target_mosque_id' => $target->id, 'confirm_name' => 'مسجد النور',
        ])->assertOk()->assertJsonPath('members', 1);

        $this->assertDatabaseMissing('mosques', ['id' => $this->mosque->id]);
        $this->assertSame($target->id, $s->fresh()->mosque_id);
        $this->assertSame(1, Checkin::where('student_id', $s->id)->where('checked_in_mosque_id', $target->id)->count());
        $this->assertSame(10, (int) StreakState::where('student_id', $s->id)->value('total_points'));
    }

    public function test_mosque_can_be_deleted_together_with_its_accounts(): void
    {
        $s = $this->student('طالب يُحذف');
        $this->approvedCheckin($s, $this->mosque, now()->subDay()->toDateString());

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/mosques/{$this->mosque->id}", [
            'members' => 'delete', 'confirm_name' => 'مسجد النور',
        ])->assertOk();

        $this->assertDatabaseMissing('users', ['id' => $s->id]);
        $this->assertSame(0, Checkin::count());
        $this->assertDatabaseHas('users', ['id' => $this->admin->id]);
    }

    public function test_admin_can_edit_reset_pin_suspend_and_delete_any_user(): void
    {
        $s = $this->student('طالب للتعديل');
        $token = $s->createToken('phone')->plainTextToken;

        $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/admin/users/{$s->id}", [
            'name' => 'اسم جديد', 'age_group' => 'high', 'pin' => '987654', 'role' => 'coordinator',
        ])->assertOk()->assertJsonPath('user.name', 'اسم جديد')->assertJsonPath('user.role', 'coordinator');

        $s->refresh();
        $this->assertTrue(Hash::check('987654', $s->pin_hash));
        $this->assertSame(0, $s->tokens()->count(), 'PIN reset signs the account out everywhere');

        $this->actingAs($this->admin, 'sanctum')->getJson("/api/v1/admin/users/{$s->id}")
            ->assertOk()->assertJsonPath('user.has_pin', true);

        $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/admin/users/{$s->id}", ['status' => 'suspended'])->assertOk();
        $this->assertSame('suspended', $s->fresh()->status);

        // Admin cannot demote or delete themself.
        $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/admin/users/{$this->admin->id}", ['status' => 'suspended'])->assertStatus(422);
        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/users/{$this->admin->id}")->assertStatus(422);

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/users/{$s->id}")->assertOk();
        $this->assertDatabaseMissing('users', ['id' => $s->id]);
        $this->assertNotEmpty($token);
    }

    public function test_suspended_user_loses_access_with_an_existing_token(): void
    {
        $s = $this->student('طالب موقوف');
        $token = $s->createToken('phone')->plainTextToken;
        $this->assertNotSame(401, $this->withToken($token)->getJson('/api/v1/points/me')->status());

        $s->update(['status' => 'suspended']);
        $this->app['auth']->forgetGuards();
        $this->withToken($token)->getJson('/api/v1/points/me')->assertStatus(401)->assertJsonPath('code', 'ACCOUNT_INACTIVE');
    }

    public function test_admin_can_add_edit_and_delete_checkins_and_points_follow(): void
    {
        $s = $this->student('طالب يدوي');
        $date = now('Asia/Amman')->subDay()->toDateString();

        $id = $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/checkins', [
            'student_id' => $s->id, 'fajr_date' => $date, 'is_early' => true, 'reason' => 'هاتفه كان مطفأ',
        ])->assertCreated()->json('checkin.id');
        $this->assertSame(15, (int) StreakState::where('student_id', $s->id)->value('total_points'));

        $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/admin/checkins/{$id}", [
            'status' => 'rejected', 'reason' => 'تبيّن أنه غائب',
        ])->assertOk()->assertJsonPath('checkin.status', 'rejected');
        $this->assertSame(0, (int) StreakState::where('student_id', $s->id)->value('total_points'));

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/checkins/{$id}")->assertOk();
        $this->assertSame(0, Checkin::count());
    }

    public function test_campaign_can_be_created_and_deleted(): void
    {
        $id = $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/campaigns', [
            'name' => 'رمضان', 'starts_at' => now()->toDateString(), 'ends_at' => now()->addDays(30)->toDateString(),
        ])->assertCreated()->assertJsonPath('campaign.status', 'draft')->json('campaign.id');

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/campaigns/{$id}", ['confirm_name' => 'خطأ'])->assertStatus(422);
        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/campaigns/{$id}", ['confirm_name' => 'رمضان'])->assertOk();
        $this->assertDatabaseMissing('campaigns', ['id' => $id]);
    }

    public function test_test_mode_opens_a_window_now_flags_checkins_and_purges_them(): void
    {
        $this->actingAs($this->admin, 'sanctum')->postJson("/api/v1/admin/mosques/{$this->mosque->id}/test-mode", ['minutes' => 30])
            ->assertOk()->assertJsonPath('mosque.test_mode_active', true)
            ->assertJsonPath('mosque.today_fajr_window.is_test', true);

        $mosque = $this->mosque->fresh();
        $eval = app(PrayerTimeService::class)->evaluateTimestamp($mosque, CarbonImmutable::now()->addMinutes(2));
        $this->assertTrue($eval['in_window']);
        $this->assertTrue($eval['is_test']);
        $this->assertTrue($eval['is_early'], 'first half of the practice window earns the early bonus');

        // A student checks in through the real sync endpoint during the practice window.
        $s = $this->student('طالب يجرّب');
        $nowMs = CarbonImmutable::now()->addMinute()->getTimestampMs();
        $this->postOutbox($s, [
            'self_checkin' => ['gps_lat' => 31.9500, 'gps_lng' => 35.9100, 'gps_utc_ms' => $nowMs, 'monotonic_utc_ms' => $nowMs, 'self_face_liveness_score' => 0.95],
        ])->assertOk();

        $checkin = Checkin::where('student_id', $s->id)->firstOrFail();
        $this->assertTrue((bool) $checkin->is_test);
        $this->assertSame('fajr', $checkin->prayer);

        // The offline pack tells the app it is a practice window.
        $this->actingAs($s, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')
            ->assertOk()->assertJsonPath('test_mode.active', true)
            ->assertJsonPath('fajr_schedule_30d.0.is_test', true);
        $this->assertNotNull(
            $this->actingAs($s, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->json('today_checkin.status'),
            'the app learns about today\'s check-in from the server'
        );

        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/mosques/{$this->mosque->id}/test-mode", ['purge' => true])
            ->assertOk()->assertJsonPath('purged_checkins', 1)->assertJsonPath('mosque.test_mode_active', false);
        $this->assertSame(0, Checkin::count());
        // After the purge the server says "no check-in today", so the phone clears its local state.
        $this->actingAs($s, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')
            ->assertOk()->assertJsonPath('today_checkin', null);
        $this->assertSame(0, (int) StreakState::where('student_id', $s->id)->value('total_points'));
    }

    public function test_logout_revokes_only_the_current_token(): void
    {
        $s = $this->student('طالب');
        $token = $s->createToken('phone')->plainTextToken;
        $other = $s->createToken('other')->plainTextToken;
        $this->withToken($token)->postJson('/api/v1/auth/logout')->assertOk()->assertJsonPath('logged_out', true);
        $this->app['auth']->forgetGuards();
        $this->withToken($token)->getJson('/api/v1/points/me')->assertUnauthorized();
        $this->app['auth']->forgetGuards();
        $this->withToken($other)->getJson('/api/v1/points/me')->assertOk();
    }

    public function test_practice_checkin_can_arrive_offline_after_the_window_closes(): void
    {
        $this->travelTo(CarbonImmutable::parse('2026-03-10 15:00:00', 'Asia/Amman'));
        $s = $this->student('طالب');
        $this->actingAs($this->admin, 'sanctum')->postJson("/api/v1/admin/mosques/{$this->mosque->id}/test-mode", ['minutes' => 30])->assertOk();
        $this->actingAs($s, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertJsonPath('fajr_schedule_30d.0.is_test', true);
        $capture = CarbonImmutable::now()->addMinutes(2)->getTimestampMs();
        $this->travel(35)->minutes();
        $this->actingAs($s, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertJsonPath('fajr_schedule_30d.0.is_test', false);
        $this->postOutbox($s, [
            'self_checkin' => ['gps_lat' => 31.95, 'gps_lng' => 35.91, 'gps_utc_ms' => $capture, 'monotonic_utc_ms' => $capture, 'self_face_liveness_score' => 0.95],
        ])->assertOk();
        $this->assertDatabaseHas('checkins', ['student_id' => $s->id, 'is_test' => true]);
    }

    public function test_student_cannot_reach_admin_endpoints(): void
    {
        $s = $this->student('طالب فضولي');
        $this->actingAs($s, 'sanctum')->deleteJson("/api/v1/admin/mosques/{$this->mosque->id}", ['members' => 'unassign', 'confirm_name' => 'مسجد النور'])->assertStatus(403);
        $this->actingAs($s, 'sanctum')->patchJson("/api/v1/admin/users/{$s->id}", ['role' => 'coordinator'])->assertStatus(403);
        $this->assertDatabaseHas('mosques', ['id' => $this->mosque->id]);
    }

    public function test_pin_login_locks_account_after_repeated_failures_and_super_admin_rejects_pin(): void
    {
        $s = $this->student('طالب مستهدف', null, ['username' => 'target.kid']);
        for ($i = 0; $i < 5; $i++) {
            $this->postJson('/api/v1/auth/login', ['identifier' => 'target.kid', 'pin' => '0000'])->assertStatus(401);
        }
        // Even the right PIN is refused while locked.
        $this->postJson('/api/v1/auth/login', ['identifier' => 'target.kid', 'pin' => '1234'])
            ->assertStatus(429)->assertJsonPath('code', 'ACCOUNT_TEMPORARILY_LOCKED');

        // Unknown and wrong-secret answers look identical (no username enumeration).
        $unknown = $this->postJson('/api/v1/auth/login', ['identifier' => 'nobody.here', 'pin' => '1234'])->assertStatus(401)->json();
        $this->assertSame('INVALID_CREDENTIALS', $unknown['code']);

        $this->admin->update(['pin_hash' => Hash::make('1111')]);
        $this->postJson('/api/v1/auth/login', ['identifier' => 'boss@example.test', 'pin' => '1111'])->assertStatus(401);
        $this->postJson('/api/v1/auth/login', ['identifier' => 'boss@example.test', 'password' => 'AdminPass-123456'])->assertOk();
        $this->assertNotNull($s->id);
    }

    public function test_supervisor_feed_and_actions_are_scoped_to_own_mosque(): void
    {
        $other = Mosque::create(['name' => 'مسجد بعيد', 'city' => 'إربد', 'latitude' => 32.5, 'longitude' => 35.85]);
        $coord = User::create(['name' => 'مشرف', 'role' => User::ROLE_COORDINATOR, 'mosque_id' => $other->id]);
        $s = $this->student('طالب');
        $c = Checkin::create([
            'campaign_id' => $this->campaign->id, 'student_id' => $s->id, 'mosque_id' => $this->mosque->id,
            'checked_in_mosque_id' => $this->mosque->id, 'fajr_date' => now()->toDateString(), 'status' => Checkin::STATUS_AWAITING_QUORUM,
        ]);

        $this->actingAs($coord, 'sanctum')->postJson('/api/v1/supervisor/co-sign', ['checkin_id' => $c->id])->assertStatus(403);
        $this->actingAs($s, 'sanctum')->getJson("/api/v1/supervisor/transparency-feed?mosque_id={$this->mosque->id}")
            ->assertOk()->assertJsonCount(0, 'awaiting_quorum');
    }
}
