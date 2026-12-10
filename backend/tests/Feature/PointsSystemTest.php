<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\Mosque;
use App\Models\PointAdjustment;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\User;
use App\Services\ZeroTrustConsensusService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class PointsSystemTest extends TestCase
{
    use RefreshDatabase;

    private Campaign $campaign;

    private Mosque $mosque;

    private Mosque $otherMosque;

    private User $admin;

    private User $coordinator;

    private User $student;

    protected function setUp(): void
    {
        parent::setUp();
        config(['fajr.admin_gate_key' => '']);

        $this->campaign = Campaign::create([
            'name' => 'حملة النقاط',
            'slug' => 'points-campaign',
            'starts_at' => now()->subDays(60)->toDateString(),
            'ends_at' => now()->addDays(30)->toDateString(),
            'points_base' => 10,
            'points_early' => 5,
            'status' => 'active',
        ]);
        $this->mosque = Mosque::create(['name' => 'مسجد النور', 'city' => 'عمّان', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active']);
        $this->otherMosque = Mosque::create(['name' => 'مسجد الهدى', 'city' => 'إربد', 'latitude' => 32.55, 'longitude' => 35.84, 'status' => 'active']);

        $this->admin = User::create(['name' => 'المدير', 'email' => 'admin@test.local', 'password' => bcrypt('secret-123'), 'role' => User::ROLE_SUPER_ADMIN, 'status' => 'active']);
        $this->coordinator = User::create(['name' => 'المشرف', 'username' => 'coord', 'role' => User::ROLE_COORDINATOR, 'mosque_id' => $this->mosque->id, 'status' => 'active', 'trust_score' => 0.9]);
        $this->student = User::create(['name' => 'يوسف', 'username' => 'yousef', 'role' => User::ROLE_STUDENT, 'mosque_id' => $this->mosque->id, 'status' => 'active', 'age_group' => 'high']);
    }

    private function approve(User $student, string $date, bool $early = false): Checkin
    {
        $checkin = Checkin::create([
            'campaign_id' => $this->campaign->id,
            'student_id' => $student->id,
            'mosque_id' => $student->mosque_id,
            'checked_in_mosque_id' => $student->mosque_id,
            'fajr_date' => $date,
            'status' => Checkin::STATUS_PENDING_REVIEW,
            'is_early' => $early,
        ]);
        app(ZeroTrustConsensusService::class)->approveCheckinAndUpdateRewards($checkin, $this->campaign, false);

        return $checkin->fresh();
    }

    private function day(int $offset): string
    {
        return CarbonImmutable::now('Asia/Amman')->subDays($offset)->toDateString();
    }

    public function test_default_rules_keep_legacy_base_plus_early(): void
    {
        $c1 = $this->approve($this->student, $this->day(2), true);
        $this->assertSame(15, $c1->points_awarded);
        $this->assertCount(2, $c1->points_breakdown);

        $this->approve($this->student, $this->day(1));
        $state = StreakState::where('student_id', $this->student->id)->first();
        $this->assertSame(25, $state->total_points);
        $this->assertSame(2, $state->current_streak);
    }

    public function test_admin_configures_escalating_rules_previews_and_recalculates_history(): void
    {
        // History approved under default rules
        foreach ([5, 4, 3] as $d) {
            $this->approve($this->student, $this->day($d));
        }
        $this->assertSame(30, StreakState::where('student_id', $this->student->id)->value('total_points'));

        $rules = [
            ['name' => 'حضور', 'kind' => 'completion', 'config' => ['points' => 5]],
            ['name' => 'متزايدة', 'kind' => 'escalating', 'config' => ['base' => 2, 'step' => 2, 'max' => 10, 'on_break' => 'reset']],
            ['name' => 'أسبوع كامل', 'kind' => 'streak_bonus', 'config' => ['length' => 3, 'points' => 20]],
        ];

        // Preview never touches the database
        $preview = $this->actingAs($this->admin, 'sanctum')
            ->postJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules/preview", ['rules' => $rules, 'pattern' => 'xxx'])
            ->assertOk();
        $this->assertSame(5 * 3 + (2 + 4 + 6) + 20, $preview->json('custom.total'));
        // Perfect month: 5×30 base + escalating (2+4+6+8 + 10×26) + one-time 20 bonus
        $this->assertSame(150 + (20 + 260) + 20, $preview->json('perfect.total'));
        $this->assertLessThan($preview->json('perfect.total'), $preview->json('one_miss.total'));
        $this->assertCount(30, $preview->json('perfect.days'));

        $this->actingAs($this->admin, 'sanctum')
            ->putJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules", ['rules' => $rules, 'daily_points_cap' => null])
            ->assertOk()
            ->assertJsonPath('recalculated_students', 1)
            ->assertJsonCount(3, 'rules');

        $state = StreakState::where('student_id', $this->student->id)->first();
        $this->assertSame(47, $state->total_points, 'History is rebuilt with the new rules');

        $show = $this->actingAs($this->admin, 'sanctum')->getJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules")->assertOk();
        $this->assertFalse($show->json('is_default'));
        $this->assertStringContainsString('تزيد 2', $show->json('rules.1.description'));
        $this->assertDatabaseHas('audit_chain', ['action' => 'points_rules_updated']);
    }

    public function test_invalid_rules_are_rejected_with_field_errors(): void
    {
        $this->actingAs($this->admin, 'sanctum')
            ->putJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules", ['rules' => [
                ['name' => '', 'kind' => 'completion', 'config' => ['points' => 5]],
                ['name' => 'x', 'kind' => 'escalating', 'config' => ['base' => 10, 'step' => 1, 'max' => 5]],
                ['name' => 'y', 'kind' => 'nope'],
            ]])
            ->assertStatus(422)
            ->assertJsonValidationErrors(['rules.0.name', 'rules.1.config.max', 'rules.2.kind']);
    }

    public function test_non_admin_cannot_touch_rules(): void
    {
        $this->actingAs($this->coordinator, 'sanctum')
            ->getJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules")
            ->assertForbidden();
    }

    public function test_admin_bulk_award_deduct_and_revert(): void
    {
        $other = User::create(['name' => 'عمر', 'username' => 'omar', 'role' => User::ROLE_STUDENT, 'mosque_id' => $this->mosque->id, 'status' => 'active']);
        $this->approve($this->student, $this->day(1));

        $this->actingAs($this->admin, 'sanctum')
            ->postJson('/api/v1/admin/point-adjustments', [
                'student_ids' => [$this->student->id, $other->id],
                'points' => 25,
                'category' => 'competition',
                'reason' => 'الفوز في مسابقة الحفظ',
            ])->assertCreated()->assertJsonPath('created', 2);

        $this->assertSame(35, StreakState::where('student_id', $this->student->id)->value('total_points'));
        $this->assertSame(25, StreakState::where('student_id', $other->id)->value('total_points'));

        $this->actingAs($this->admin, 'sanctum')
            ->postJson('/api/v1/admin/point-adjustments', [
                'student_ids' => [$other->id], 'points' => -40, 'category' => 'behavior', 'reason' => 'تصحيح خطأ',
            ])->assertCreated();
        $this->assertSame(0, StreakState::where('student_id', $other->id)->value('total_points'), 'Totals never go below zero');

        $adj = PointAdjustment::where('student_id', $other->id)->where('points', -40)->first();
        $this->actingAs($this->admin, 'sanctum')->deleteJson("/api/v1/admin/point-adjustments/{$adj->id}")->assertOk();
        $this->assertSame(25, StreakState::where('student_id', $other->id)->value('total_points'));

        // Approving a new check-in keeps manual points
        $this->approve($this->student, CarbonImmutable::now('Asia/Amman')->toDateString());
        $this->assertSame(45, StreakState::where('student_id', $this->student->id)->value('total_points'));

        $this->actingAs($this->admin, 'sanctum')->getJson('/api/v1/admin/point-adjustments')->assertOk()->assertJsonCount(2, 'adjustments');
        $this->assertDatabaseHas('audit_chain', ['action' => 'points_deducted_manually']);
        $this->assertDatabaseHas('audit_chain', ['action' => 'points_adjustment_reverted']);
    }

    public function test_supervisor_quick_points_limited_to_own_mosque_and_magnitude(): void
    {
        $outsider = User::create(['name' => 'غريب', 'username' => 'outsider', 'role' => User::ROLE_STUDENT, 'mosque_id' => $this->otherMosque->id, 'status' => 'active']);

        $roster = $this->actingAs($this->coordinator, 'sanctum')->getJson('/api/v1/supervisor/points/roster')->assertOk();
        $this->assertSame([$this->student->id], array_column($roster->json('students'), 'id'));

        $this->actingAs($this->coordinator, 'sanctum')
            ->postJson('/api/v1/supervisor/points/adjust', ['student_ids' => [$this->student->id], 'points' => 10, 'category' => 'helper', 'reason' => 'أحضر صديقاً'])
            ->assertCreated()
            ->assertJsonPath('totals.0.total_points', 10);

        $this->actingAs($this->coordinator, 'sanctum')
            ->postJson('/api/v1/supervisor/points/adjust', ['student_ids' => [$outsider->id], 'points' => 5, 'category' => 'encouragement', 'reason' => 'محاولة'])
            ->assertForbidden();

        $this->actingAs($this->coordinator, 'sanctum')
            ->postJson('/api/v1/supervisor/points/adjust', ['student_ids' => [$this->student->id], 'points' => 500, 'category' => 'encouragement', 'reason' => 'كثير'])
            ->assertStatus(422)->assertJsonValidationErrors(['points']);

        $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/supervisor/points/roster')->assertForbidden();
    }

    public function test_student_summary_shows_live_streak_next_reward_and_timeline(): void
    {
        $this->actingAs($this->admin, 'sanctum')->putJson("/api/v1/admin/campaigns/{$this->campaign->id}/point-rules", ['rules' => [
            ['name' => 'حضور', 'kind' => 'completion', 'config' => ['points' => 10]],
            ['name' => 'خمسة أيام', 'kind' => 'streak_bonus', 'config' => ['length' => 5, 'points' => 40]],
        ]])->assertOk();

        foreach ([3, 2, 1] as $d) {
            $this->approve($this->student, $this->day($d));
        }
        PointAdjustment::create(['campaign_id' => $this->campaign->id, 'student_id' => $this->student->id, 'actor_id' => $this->coordinator->id, 'points' => 5, 'category' => 'encouragement', 'reason' => 'أحسنت', 'fajr_date' => $this->day(1)]);
        app(\App\Domain\Points\PointsLedgerService::class)->refreshTotals($this->student, $this->campaign);

        $res = $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/points/me')->assertOk();
        $res->assertJsonPath('total_points', 35)
            ->assertJsonPath('current_streak', 3)
            ->assertJsonPath('attended_today', false)
            ->assertJsonPath('next_potential', 10)
            ->assertJsonPath('next_milestone.at', 5)
            ->assertJsonPath('next_milestone.left', 2);
        $this->assertCount(4, $res->json('timeline'));
        $this->assertNotEmpty($res->json('hint'));
        $this->assertCount(2, $res->json('rules'));

        // A missed day drops the LIVE streak to zero even before the next approval
        $this->travel(2)->days();
        $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/points/me')->assertOk()->assertJsonPath('current_streak', 0);
    }

    public function test_excused_day_keeps_streak_in_ledger(): void
    {
        $this->approve($this->student, $this->day(4));
        StreakFreeze::create(['student_id' => $this->student->id, 'campaign_id' => $this->campaign->id, 'fajr_date' => $this->day(3), 'reason' => 'مرض', 'status' => 'approved']);
        $this->approve($this->student, $this->day(2));

        $this->assertSame(2, StreakState::where('student_id', $this->student->id)->value('current_streak'));
    }

    public function test_disputed_checkin_loses_its_points(): void
    {
        $checkin = $this->approve($this->student, $this->day(1));
        $this->assertSame(10, StreakState::where('student_id', $this->student->id)->value('total_points'));

        $checkin->update(['status' => Checkin::STATUS_REJECTED]);
        app(\App\Domain\Points\PointsLedgerService::class)->recalculateStudent($this->student, $this->campaign);

        $this->assertSame(0, StreakState::where('student_id', $this->student->id)->value('total_points'));
    }
}
