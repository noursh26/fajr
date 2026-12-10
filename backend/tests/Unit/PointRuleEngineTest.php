<?php

namespace Tests\Unit;

use App\Domain\Points\PointRuleEngine;
use PHPUnit\Framework\TestCase;

class PointRuleEngineTest extends TestCase
{
    private PointRuleEngine $engine;

    protected function setUp(): void
    {
        parent::setUp();
        $this->engine = new PointRuleEngine;
    }

    private function rule(string $kind, array $config, string $name = 'r', bool $active = true): array
    {
        static $i = 0;
        $i++;

        return ['key' => 'k'.$i, 'name' => $name, 'kind' => $kind, 'config' => $config, 'is_active' => $active];
    }

    public function test_fixed_points_and_early_bonus(): void
    {
        $rules = [$this->rule('completion', ['points' => 10]), $this->rule('early_bonus', ['points' => 5])];
        $r = $this->engine->simulate($rules, 'xe-x');

        $this->assertSame([10, 15, 0, 10], array_column($r['days'], 'points'));
        $this->assertSame(35, $r['total']);
        $this->assertSame(1, $r['streak']);
        $this->assertSame(2, $r['best_streak']);
    }

    public function test_escalating_points_grow_with_commitment_and_reset_on_miss(): void
    {
        $rules = [$this->rule('escalating', ['base' => 5, 'step' => 2, 'max' => 11, 'on_break' => 'reset'])];
        $r = $this->engine->simulate($rules, 'xxxxx-xx');

        // 5, 7, 9, 11, 11 (capped) | miss → back to base | 5, 7
        $this->assertSame([5, 7, 9, 11, 11, 0, 5, 7], array_column($r['days'], 'points'));
    }

    public function test_escalating_break_policies_percent_fixed_keep(): void
    {
        $percent = $this->engine->simulate([$this->rule('escalating', ['base' => 2, 'step' => 4, 'on_break' => 'percent', 'break_value' => 50])], 'xxxx-x');
        // 2, 6, 10, 14 → next would be 18, miss halves it → 9
        $this->assertSame(9, end($percent['days'])['points']);

        $fixed = $this->engine->simulate([$this->rule('escalating', ['base' => 2, 'step' => 4, 'on_break' => 'fixed', 'break_value' => 5])], 'xxxx-x');
        $this->assertSame(13, end($fixed['days'])['points']);

        $keep = $this->engine->simulate([$this->rule('escalating', ['base' => 2, 'step' => 4, 'on_break' => 'keep'])], 'xxxx-x');
        $this->assertSame(18, end($keep['days'])['points']);
    }

    public function test_excused_day_keeps_streak_and_escalation(): void
    {
        $rules = [$this->rule('escalating', ['base' => 1, 'step' => 1]), $this->rule('streak_bonus', ['length' => 4, 'points' => 20])];
        $r = $this->engine->simulate($rules, 'xxfxx');

        $this->assertSame([1, 2, 0, 3 + 0, 4 + 20], array_column($r['days'], 'points'));
        $this->assertSame(4, $r['streak']);
        $this->assertTrue($r['days'][2]['frozen']);
    }

    public function test_streak_bonus_once_vs_repeat(): void
    {
        $once = $this->engine->simulate([$this->rule('streak_bonus', ['length' => 3, 'points' => 30, 'repeat' => false])], 'xxxxxx-xxx');
        $this->assertSame(30, $once['total'], 'A one-time bonus is paid once per campaign');

        $repeat = $this->engine->simulate([$this->rule('streak_bonus', ['length' => 3, 'points' => 30, 'repeat' => true])], 'xxxxxx-xxx');
        $this->assertSame(90, $repeat['total'], 'Repeated bonus pays at 3, 6 and again 3 after the reset');
    }

    public function test_daily_cap_is_allocated_in_rule_order(): void
    {
        $rules = [$this->rule('completion', ['points' => 10], 'base'), $this->rule('early_bonus', ['points' => 8], 'early')];
        $r = $this->engine->simulate($rules, 'e', 12);

        $this->assertSame(12, $r['days'][0]['points']);
        $this->assertSame([10, 2], array_column($r['days'][0]['breakdown'], 'points'));
    }

    public function test_inactive_and_out_of_range_rules_pay_nothing(): void
    {
        $rules = [
            $this->rule('completion', ['points' => 10], 'off', false),
            ['key' => 'dated', 'name' => 'dated', 'kind' => 'completion', 'config' => ['points' => 7], 'from' => '2027-01-03', 'until' => '2027-01-04'],
        ];
        $r = $this->engine->simulate($rules, 'xxxxx', null, '2027-01-01');

        $this->assertSame([0, 0, 7, 7, 0], array_column($r['days'], 'points'));
    }

    public function test_next_milestone_potential_and_hint(): void
    {
        $rules = [
            $this->rule('completion', ['points' => 10]),
            $this->rule('streak_bonus', ['length' => 7, 'points' => 50]),
            $this->rule('streak_bonus', ['length' => 5, 'points' => 15, 'repeat' => true]),
        ];
        $m = $this->engine->nextMilestone($rules, 3, '2027-01-04');
        $this->assertSame(['at' => 5, 'points' => 15, 'left' => 2], $m);

        $m6 = $this->engine->nextMilestone($rules, 6, '2027-01-07');
        $this->assertSame(['at' => 7, 'points' => 50, 'left' => 1], $m6);
        $this->assertStringContainsString('7', $this->engine->hint(10, $m6, false));

        $before = $this->engine->simulate($rules, 'xxxxxx')['days'];
        $this->assertSame(60, $this->engine->potential($before, $rules, '2027-01-07'));
    }
}
