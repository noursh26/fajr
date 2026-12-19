<?php

namespace App\Domain\Points;

use App\Models\PointRule;

/**
 * The Fajr points engine. Pure: no database and no clock — every input is passed in,
 * so approvals, full recalculation, the admin "preview" chart and the student's
 * "next reward" hint all share ONE implementation.
 *
 * A day is: ['date' => 'Y-m-d', 'attended' => bool, 'early' => bool, 'frozen' => bool].
 * Days are given in calendar order (the caller fills the gaps between attended days).
 *
 *  - attended            → rules pay, streak +1, escalating reward grows by `step` (up to `max`)
 *  - frozen (excused)    → neutral: nothing paid, streak and escalation kept as they are
 *  - missed              → streak resets to 0, escalating reward follows its `on_break` policy
 *
 * Rule kinds (`config` keys):
 *  - completion   {points}                                  fixed points per attended Fajr
 *  - early_bonus  {points}                                  extra points when the student came early
 *  - streak_bonus {length, points, repeat}                  bonus on reaching N consecutive days (once, or every N)
 *  - escalating   {base, step, max?, on_break, break_value} points that grow with commitment:
 *                 on_break = reset (back to base) | percent (lose X%) | fixed (lose X points) | keep (no loss)
 *
 * `$dailyCap` caps the day's total, allocated in rule order.
 */
final class PointRuleEngine
{
    /**
     * @param  list<array{date:string, attended:bool, early?:bool, frozen?:bool}>  $days
     * @param  list<array{key:string, name:string, kind:string, config:array, is_active?:bool, from?:?string, until?:?string}>  $rules
     * @return array{days: list<array>, streak:int, best_streak:int, total:int, escalation: array<string,float>, bonus_paid: array<string,bool>}
     */
    public function replay(array $days, array $rules, ?int $dailyCap = null): array
    {
        $streak = 0;
        $best = 0;
        $total = 0;
        $escalation = [];
        $paid = [];
        $outcomes = [];

        foreach ($days as $day) {
            $date = $day['date'];
            $attended = (bool) ($day['attended'] ?? false);
            $early = $attended && (bool) ($day['early'] ?? false);
            $frozen = ! $attended && (bool) ($day['frozen'] ?? false);
            $streakIfDone = $streak + 1;
            $breakdown = [];

            foreach ($rules as $rule) {
                if (! $this->isEffectiveOn($rule, $date)) {
                    continue;
                }
                $key = $rule['key'];
                $c = $rule['config'] ?? [];
                $active = (bool) ($rule['is_active'] ?? true);
                $points = 0;

                switch ($rule['kind']) {
                    case PointRule::KIND_COMPLETION:
                        $points = $active && $attended ? max(0, (int) ($c['points'] ?? 0)) : 0;
                        break;

                    case PointRule::KIND_EARLY_BONUS:
                        $points = $active && $early ? max(0, (int) ($c['points'] ?? 0)) : 0;
                        break;

                    case PointRule::KIND_STREAK_BONUS:
                        if (! $active || ! $attended) {
                            break;
                        }
                        $length = max(1, (int) ($c['length'] ?? 1));
                        $repeat = (bool) ($c['repeat'] ?? false);
                        $hit = $repeat
                            ? $streakIfDone % $length === 0
                            : ($streakIfDone === $length && empty($paid[$key]));
                        if ($hit) {
                            $points = max(0, (int) ($c['points'] ?? 0));
                            if (! $repeat) {
                                $paid[$key] = true;
                            }
                        }
                        break;

                    case PointRule::KIND_ESCALATING:
                        if (! $active) {
                            break;
                        }
                        $current = $this->clampReward($escalation[$key] ?? (float) ($c['base'] ?? 0), $c);
                        if ($attended) {
                            $points = (int) floor($current);
                            $escalation[$key] = $this->clampReward($current + (float) ($c['step'] ?? 0), $c);
                        } elseif ($frozen) {
                            $escalation[$key] = $current;
                        } else {
                            $escalation[$key] = $this->applyBreak($current, $c);
                        }
                        break;
                }

                if ($points > 0) {
                    $breakdown[] = [
                        'rule_key' => $key,
                        'kind' => $rule['kind'],
                        'label' => $rule['name'],
                        'points' => $points,
                    ];
                }
            }

            $breakdown = $this->applyCap($breakdown, $dailyCap);
            $dayPoints = (int) array_sum(array_column($breakdown, 'points'));

            if ($attended) {
                $streak++;
                $best = max($best, $streak);
            } elseif (! $frozen) {
                $streak = 0;
            }
            $total += $dayPoints;

            $outcomes[] = [
                'date' => $date,
                'attended' => $attended,
                'early' => $early,
                'frozen' => $frozen,
                'streak' => $streak,
                'points' => $dayPoints,
                'breakdown' => $breakdown,
            ];
        }

        return [
            'days' => $outcomes,
            'streak' => $streak,
            'best_streak' => $best,
            'total' => $total,
            'escalation' => $escalation,
            'bonus_paid' => $paid,
        ];
    }

    /**
     * Points the student would earn by attending `$date` (optionally early), given the days before it.
     *
     * @param  list<array>  $before
     * @param  list<array>  $rules
     */
    public function potential(array $before, array $rules, string $date, bool $early = false, ?int $dailyCap = null): int
    {
        $result = $this->replay([...$before, ['date' => $date, 'attended' => true, 'early' => $early]], $rules, $dailyCap);
        $last = end($result['days']);

        return $last ? (int) $last['points'] : 0;
    }

    /**
     * The next streak bonus reachable from `$streak`: ['at' => streak length, 'points' => bonus, 'left' => days], or null.
     *
     * @param  list<array>  $rules
     * @param  array<string,bool>  $bonusPaid
     */
    public function nextMilestone(array $rules, int $streak, string $date, array $bonusPaid = []): ?array
    {
        $best = null;
        foreach ($rules as $rule) {
            if ($rule['kind'] !== PointRule::KIND_STREAK_BONUS || ! ($rule['is_active'] ?? true) || ! $this->isEffectiveOn($rule, $date)) {
                continue;
            }
            $length = max(1, (int) ($rule['config']['length'] ?? 1));
            $points = (int) ($rule['config']['points'] ?? 0);
            if ($points <= 0) {
                continue;
            }
            if ($rule['config']['repeat'] ?? false) {
                $at = (intdiv($streak, $length) + 1) * $length;
            } elseif (empty($bonusPaid[$rule['key']]) && $streak < $length) {
                $at = $length;
            } else {
                continue;
            }
            if ($best === null || $at < $best['at']) {
                $best = ['at' => $at, 'points' => $points];
            } elseif ($at === $best['at']) {
                $best['points'] += $points;
            }
        }

        if ($best !== null) {
            $best['left'] = $best['at'] - $streak;
        }

        return $best;
    }

    /**
     * A short Arabic sentence about the next reward, shown on the student's home screen.
     */
    public function hint(int $potential, ?array $milestone, bool $attendedToday): ?string
    {
        if ($milestone !== null && $milestone['left'] > 0) {
            if ($milestone['left'] === 1 && ! $attendedToday) {
                return 'احضر فجر الغد لتكمل '.$milestone['at'].' أيام متتالية وتنال '.$milestone['points'].' نقطة إضافية';
            }

            return 'بقي '.$milestone['left'].' '.($milestone['left'] <= 10 ? 'أيام' : 'يوماً').' متتالية لتنال مكافأة '.$milestone['points'].' نقطة';
        }
        if ($potential > 0) {
            return 'حضورك الفجر القادم يمنحك '.$potential.' نقطة';
        }

        return null;
    }

    /**
     * Simulate a scenario for the admin preview chart: `$pattern` is a string of
     * 'x' (attended), 'e' (attended early), 'f' (frozen), '-' (missed), one char per day.
     *
     * @param  list<array>  $rules
     */
    public function simulate(array $rules, string $pattern, ?int $dailyCap = null, ?string $startDate = null): array
    {
        $days = [];
        $date = new \DateTimeImmutable($startDate ?? now()->toDateString());
        foreach (str_split($pattern) as $ch) {
            $days[] = [
                'date' => $date->format('Y-m-d'),
                'attended' => in_array($ch, ['x', 'e'], true),
                'early' => $ch === 'e',
                'frozen' => $ch === 'f',
            ];
            $date = $date->modify('+1 day');
        }

        return $this->replay($days, $rules, $dailyCap);
    }

    private function isEffectiveOn(array $rule, string $date): bool
    {
        $from = $rule['from'] ?? null;
        $until = $rule['until'] ?? null;

        return ($from === null || $date >= $from) && ($until === null || $date <= $until);
    }

    private function clampReward(float $reward, array $c): float
    {
        if (isset($c['max']) && $c['max'] !== null && $c['max'] !== '') {
            $reward = min($reward, (float) $c['max']);
        }

        return max($reward, 0.0);
    }

    private function applyBreak(float $reward, array $c): float
    {
        $base = (float) ($c['base'] ?? 0);
        $value = (float) ($c['break_value'] ?? 0);

        return match ($c['on_break'] ?? 'reset') {
            'keep' => $reward,
            'percent' => max($base, floor($reward * (100 - min(100, max(0, $value))) / 100)),
            'fixed' => max($base, $reward - max(0, $value)),
            default => $base,
        };
    }

    /** Trim the day's breakdown to the cap, in rule order. */
    private function applyCap(array $breakdown, ?int $cap): array
    {
        if ($cap === null) {
            return $breakdown;
        }
        $left = max(0, $cap);
        $out = [];
        foreach ($breakdown as $row) {
            $row['points'] = min($row['points'], $left);
            $left -= $row['points'];
            if ($row['points'] > 0) {
                $out[] = $row;
            }
        }

        return $out;
    }
}
