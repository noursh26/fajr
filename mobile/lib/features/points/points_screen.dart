import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';

/// "My points": the total, what tomorrow is worth (points grow with the streak),
/// the next milestone bonus, the mosque's rules in plain words, and the history.
class PointsScreen extends StatefulWidget {
  const PointsScreen({super.key});

  @override
  State<PointsScreen> createState() => _PointsScreenState();
}

class _PointsScreenState extends State<PointsScreen> {
  PointsSummary? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.services.backend.fetchMyPoints();
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final d = _data;

    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, 120),
              sliver: SliverList.list(children: [
                Text('نقاطي', style: t.displaySmall),
                const SizedBox(height: Gap.lg),
                if (d == null && _error == null) ..._skeleton(p),
                if (d == null && _error != null)
                  EmptyState(icon: Icons.wifi_off_rounded, title: 'تعذّر تحميل النقاط', message: _error!, actionLabel: 'إعادة المحاولة', onAction: _load),
                if (d != null) ...[
                  FadeSlideIn(child: _TotalCard(d: d)),
                  const SizedBox(height: Gap.md),
                  FadeSlideIn(index: 1, child: _TomorrowCard(d: d)),
                  const SizedBox(height: Gap.lg),
                  if (d.rules.isNotEmpty) ...[
                    FadeSlideIn(index: 2, child: Text('كيف أكسب النقاط؟', style: t.headlineSmall)),
                    const SizedBox(height: Gap.sm),
                    FadeSlideIn(
                      index: 3,
                      child: GroupedSection(children: [
                        for (final r in d.rules)
                          GroupedRow(icon: _ruleIcon(r.kind), iconColor: _ruleColor(p, r.kind), title: r.name, subtitle: r.description, showChevron: false),
                      ]),
                    ),
                    const SizedBox(height: Gap.lg),
                  ],
                  FadeSlideIn(index: 4, child: Text('السجل', style: t.headlineSmall)),
                  const SizedBox(height: Gap.sm),
                  if (d.timeline.isEmpty)
                    const EmptyState(icon: Icons.history_rounded, title: 'لا يوجد سجل بعد', message: 'أول فجر تحضره سيظهر هنا مع نقاطه.')
                  else
                    for (var i = 0; i < d.timeline.length; i++)
                      FadeSlideIn(index: 5 + i, child: Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: _EntryTile(e: d.timeline[i]))),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _skeleton(FajrPalette p) => [
        for (final h in [180.0, 120.0, 64.0, 64.0])
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.md),
            child: _Pulse(child: Container(height: h, decoration: ShapeDecoration(color: p.surface, shape: continuous(Radii.card)))),
          ),
      ];

  static IconData _ruleIcon(String kind) => switch (kind) {
        'completion' => Icons.mosque_rounded,
        'early_bonus' => Icons.alarm_on_rounded,
        'streak_bonus' => Icons.workspace_premium_rounded,
        'escalating' => Icons.trending_up_rounded,
        _ => Icons.star_rounded,
      };

  static Color _ruleColor(FajrPalette p, String kind) => switch (kind) {
        'early_bonus' => p.info,
        'streak_bonus' => p.success,
        'escalating' => p.accentText,
        _ => p.accentText,
      };
}

class _TotalCard extends StatelessWidget {
  final PointsSummary d;
  const _TotalCard({required this.d});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return FajrCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('مجموع نقاطك', style: t.titleSmall?.copyWith(color: p.secondaryLabel)),
        const SizedBox(height: 4),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          AnimatedNumber(
            value: d.totalPoints,
            duration: const Duration(milliseconds: 1200),
            style: t.displaySmall?.copyWith(fontSize: 52, height: 1.1, color: p.accentText, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          const SizedBox(width: Gap.xs),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('نقطة', style: t.titleMedium)),
        ]),
        const SizedBox(height: Gap.md),
        Wrap(spacing: Gap.xs, runSpacing: Gap.xs, children: [
          StatusPill(label: 'الحضور ${d.checkinPoints}', color: p.accentText, icon: Icons.mosque_rounded),
          if (d.adjustmentPoints != 0)
            StatusPill(
              label: '${d.adjustmentPoints > 0 ? 'مكافآت' : 'خصومات'} ${d.adjustmentPoints.abs()}',
              color: d.adjustmentPoints > 0 ? p.success : p.danger,
              icon: d.adjustmentPoints > 0 ? Icons.card_giftcard_rounded : Icons.remove_circle_rounded,
            ),
          StatusPill(label: 'أطول سلسلة ${d.longestStreak}', color: p.info, icon: Icons.local_fire_department_rounded),
          StatusPill(label: '${d.approvedDays} يوم', color: p.secondaryLabel, icon: Icons.calendar_month_rounded),
        ]),
      ]),
    );
  }
}

class _TomorrowCard extends StatelessWidget {
  final PointsSummary d;
  const _TomorrowCard({required this.d});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final m = d.nextMilestone;
    final milestoneProgress = m == null || m.at == 0 ? 0.0 : ((m.at - m.left) / m.at).clamp(0.0, 1.0);
    return FajrCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
            child: Icon(Icons.local_fire_department_rounded, color: p.accentText, size: 28),
          ),
          const SizedBox(width: Gap.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('سلسلتك الآن ${d.currentStreak} يوم', style: t.titleMedium),
              Text(
                d.attendedToday ? 'حضورك القادم يساوي ${d.nextPotential} نقطة' : 'حضور الفجر القادم يساوي ${d.nextPotential} نقطة',
                style: t.bodyMedium,
              ),
            ]),
          ),
          PopIn(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: ShapeDecoration(color: p.accent, shape: const StadiumBorder()),
              child: Text('+${d.nextPotential}', style: t.titleMedium?.copyWith(color: p.onAccent)),
            ),
          ),
        ]),
        if (m != null) ...[
          const SizedBox(height: Gap.md),
          Row(children: [
            Expanded(child: Text('مكافأة ${m.at} يوماً متتالية', style: t.titleSmall)),
            Text('+${m.points}', style: t.titleSmall?.copyWith(color: p.success)),
          ]),
          const SizedBox(height: Gap.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: milestoneProgress),
              duration: Motion.of(context, const Duration(milliseconds: 900)),
              curve: Motion.enter,
              builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 10, backgroundColor: p.surfaceRaised, color: p.success),
            ),
          ),
          const SizedBox(height: 4),
          Text(m.left == 1 ? 'تبقّى يوم واحد!' : 'تبقّى ${m.left} أيام', style: t.bodySmall),
        ],
        if (d.hint != null && d.hint!.isNotEmpty) ...[
          const SizedBox(height: Gap.md),
          Row(children: [
            Icon(Icons.tips_and_updates_rounded, size: 18, color: p.accentText),
            const SizedBox(width: 6),
            Expanded(child: Text(d.hint!, style: t.bodySmall?.copyWith(color: p.label))),
          ]),
        ],
      ]),
    );
  }
}

class _EntryTile extends StatefulWidget {
  final PointsEntry e;
  const _EntryTile({required this.e});

  @override
  State<_EntryTile> createState() => _EntryTileState();
}

class _EntryTileState extends State<_EntryTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final e = widget.e;
    final positive = e.points >= 0;
    final canOpen = e.breakdown.length > 1;
    return FajrCard(
      radius: Radii.tile,
      padding: const EdgeInsets.all(Gap.md),
      onTap: canOpen ? () => setState(() => _open = !_open) : null,
      child: Column(children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: (positive ? p.success : p.danger).withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(
              e.type == 'adjustment' ? (positive ? Icons.card_giftcard_rounded : Icons.remove_circle_rounded) : (e.isEarly ? Icons.alarm_on_rounded : Icons.mosque_rounded),
              color: positive ? p.success : p.danger,
              size: 20,
            ),
          ),
          const SizedBox(width: Gap.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.title, style: t.titleSmall),
              Text([e.date, if (e.actor != null) e.actor!].join(' · '), style: t.bodySmall),
            ]),
          ),
          Text('${positive ? '+' : '−'}${e.points.abs()}', style: t.titleMedium?.copyWith(color: positive ? p.success : p.danger)),
          if (canOpen)
            AnimatedRotation(
              turns: _open ? 0.5 : 0,
              duration: Motion.of(context, Motion.medium),
              curve: Motion.enter,
              child: Icon(Icons.expand_more_rounded, color: p.secondaryLabel),
            ),
        ]),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: Gap.sm),
                  child: Column(children: [
                    for (final b in e.breakdown)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(children: [
                          const SizedBox(width: 52),
                          Expanded(child: Text(b.label, style: t.bodySmall)),
                          Text('+${b.points}', style: t.labelMedium),
                        ]),
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}

class _Pulse extends StatefulWidget {
  final Widget child;
  const _Pulse({required this.child});
  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!Motion.reduced(context) && !_c.isAnimating) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: Tween(begin: 0.55, end: 1.0).animate(_c), child: widget.child);
}
