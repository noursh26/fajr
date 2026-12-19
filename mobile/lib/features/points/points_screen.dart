import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../home/dawn_dial.dart';

/// "My points": the total, what tomorrow is worth (points grow with the streak),
/// the next milestone bonus, the mosque's rules in plain words, and the history.
class PointsScreen extends StatefulWidget {
  final DateTime? today;
  const PointsScreen({super.key, this.today});

  @override
  State<PointsScreen> createState() => _PointsScreenState();
}

class _PointsScreenState extends State<PointsScreen> {
  PointsSummary? _data;
  String? _error;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    final api = context.services.backend;
    if (_data == null) {
      final last = await api.cachedMyPoints();
      if (!mounted || revision != _revision) return;
      if (last != null) setState(() => _data = last);
    }
    try {
      final d = await api.fetchMyPoints();
      if (mounted && revision == _revision) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } on BackendException catch (e) {
      if (mounted && revision == _revision) setState(() => _error = e.message);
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
                  EmptyState(
                      icon: Icons.wifi_off_rounded,
                      title: 'تعذّر تحميل النقاط',
                      message: _error!,
                      actionLabel: 'إعادة المحاولة',
                      onAction: _load),
                if (d != null) ...[
                  if (_error != null) RefreshNotice(retry: _load),
                  _PointsHero(d: d, today: widget.today ?? DateTime.now()),
                  const SizedBox(height: Gap.lg),
                  FadeSlideIn(index: 4, child: _TomorrowCard(d: d)),
                  const SizedBox(height: Gap.lg),
                  if (d.rules.isNotEmpty) ...[
                    FadeSlideIn(index: 5, child: Text('كيف أكسب النقاط؟', style: t.headlineSmall)),
                    const SizedBox(height: Gap.sm),
                    FadeSlideIn(
                      index: 6,
                      child: GroupedSection(children: [
                        for (final r in d.rules)
                          GroupedRow(
                              icon: _ruleIcon(r.kind),
                              iconColor: _ruleColor(p, r.kind),
                              title: r.name,
                              subtitle: r.description,
                              showChevron: false),
                      ]),
                    ),
                    const SizedBox(height: Gap.lg),
                  ],
                  FadeSlideIn(index: 7, child: Text('السجل', style: t.headlineSmall)),
                  const SizedBox(height: Gap.sm),
                  if (d.timeline.isEmpty)
                    const EmptyState(
                        icon: Icons.history_rounded, title: 'لا يوجد سجل بعد', message: 'أول فجر تحضره سيظهر هنا مع نقاطه.')
                  else
                    for (var i = 0; i < d.timeline.length; i++)
                      FadeSlideIn(
                          index: 8 + math.min(i, 8),
                          child:
                              Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: _EntryTile(e: d.timeline[i]))),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _skeleton(FajrPalette p) => [
        Center(
          child: _Pulse(
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.surface, width: 8)),
            ),
          ),
        ),
        const SizedBox(height: Gap.lg),
        for (final h in [88.0, 120.0, 64.0])
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.md),
            child: _Pulse(
                child: Container(height: h, decoration: ShapeDecoration(color: p.surface, shape: continuous(Radii.card)))),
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

/// The same ring as the Today screen: it fills toward the next streak bonus, with the
/// total counting up in its middle. Under it, three numbers and the last two weeks.
class _PointsHero extends StatelessWidget {
  final PointsSummary d;
  final DateTime today;
  const _PointsHero({required this.d, required this.today});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final m = d.nextMilestone;
    final progress = m == null ? 1.0 : (m.at == 0 ? 0.0 : ((m.at - m.left) / m.at).clamp(0.0, 1.0));
    return LayoutBuilder(builder: (context, c) {
      final size = math.min(c.maxWidth * 0.66, 248.0);
      return Column(children: [
        FadeSlideIn(
          child: DawnDial(
            size: size,
            ring: DialRing.timer,
            value: progress,
            color: p.accent,
            child: Center(
              child: FittedBox(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('مجموع نقاطك', style: t.titleSmall?.copyWith(color: p.secondaryLabel)),
                  AnimatedNumber(
                    value: d.totalPoints,
                    duration: const Duration(milliseconds: 1400),
                    style: t.displaySmall?.copyWith(
                      fontSize: 56,
                      height: 1.1,
                      color: p.accentText,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text('نقطة', style: t.titleMedium),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: Gap.sm),
        FadeSlideIn(
          index: 1,
          child: m == null
              ? Text('سلسلتك ${d.currentStreak} يوم', style: t.bodyMedium)
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(
                      m.left == 1 ? 'يوم واحد لمكافأة ${m.at} يوماً' : '${m.left} أيام لمكافأة ${m.at} يوماً',
                      style: t.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: Gap.xs),
                  Text('+${m.points}', style: t.titleSmall?.copyWith(color: p.success)),
                ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 2,
          child: Row(children: [
            Expanded(
                child: _Stat(icon: Icons.mosque_rounded, color: p.accentText, value: d.checkinPoints, label: 'نقاط الحضور')),
            const SizedBox(width: Gap.xs),
            Expanded(
                child: _Stat(
                    icon: Icons.local_fire_department_rounded, color: p.info, value: d.longestStreak, label: 'أطول سلسلة')),
            const SizedBox(width: Gap.xs),
            Expanded(
                child: _Stat(icon: Icons.calendar_month_rounded, color: p.success, value: d.approvedDays, label: 'يوم حضور')),
          ]),
        ),
        if (d.adjustmentPoints != 0) ...[
          const SizedBox(height: Gap.xs),
          FadeSlideIn(
            index: 2,
            child: StatusPill(
              label: '${d.adjustmentPoints > 0 ? 'مكافآت' : 'خصومات'} ${d.adjustmentPoints.abs()}',
              color: d.adjustmentPoints > 0 ? p.success : p.danger,
              icon: d.adjustmentPoints > 0 ? Icons.card_giftcard_rounded : Icons.remove_circle_rounded,
            ),
          ),
        ],
        const SizedBox(height: Gap.md),
        FadeSlideIn(index: 3, child: _LastDays(timeline: d.timeline, today: today)),
      ]);
    });
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final Color color;
  final int value;
  final String label;
  const _Stat({required this.icon, required this.color, required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return FajrCard(
      radius: Radii.tile,
      padding: const EdgeInsets.symmetric(horizontal: Gap.xs, vertical: Gap.sm),
      child: Column(children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(height: 2),
        AnimatedNumber(
            value: value,
            duration: const Duration(milliseconds: 1100),
            style: t.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text(label, style: t.bodySmall?.copyWith(color: p.secondaryLabel), maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}

/// The last fourteen days as dots, oldest on the right (reading order), each one lit
/// where an approved check-in earned points. They light up one after another.
class _LastDays extends StatelessWidget {
  final List<PointsEntry> timeline;
  final DateTime today;
  const _LastDays({required this.timeline, required this.today});

  static const days = 14;

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final attended = {
      for (final e in timeline)
        if (e.type == 'checkin' && e.points > 0) e.date,
    };

    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final lit = [
      for (var i = days - 1; i >= 0; i--) attended.contains(key(DateTime(today.year, today.month, today.day - i))),
    ];
    final count = lit.where((x) => x).length;
    return FajrCard(
      radius: Radii.tile,
      padding: const EdgeInsets.all(Gap.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('آخر أسبوعين', style: t.titleSmall)),
          Text('$count من $days', style: t.labelMedium?.copyWith(color: p.secondaryLabel)),
        ]),
        const SizedBox(height: Gap.sm),
        LayoutBuilder(builder: (context, c) {
          final dot = math.min(22.0, (c.maxWidth - (days - 1) * 4) / days);
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < days; i++)
                PopIn(
                  delay: Duration(milliseconds: 40 * i),
                  child: Container(
                    width: dot,
                    height: dot,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: lit[i] ? p.accent : p.label.withValues(alpha: 0.08),
                      border: i == days - 1 ? Border.all(color: p.accentText, width: 1.5) : null,
                    ),
                    child: lit[i] ? Icon(Icons.check_rounded, size: dot * 0.62, color: p.onAccent) : null,
                  ),
                ),
            ],
          );
        }),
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
                d.attendedToday
                    ? 'حضورك القادم يساوي ${d.nextPotential} نقطة'
                    : 'حضور الفجر القادم يساوي ${d.nextPotential} نقطة',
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
            decoration:
                BoxDecoration(color: (positive ? p.success : p.danger).withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(
              e.type == 'adjustment'
                  ? (positive ? Icons.card_giftcard_rounded : Icons.remove_circle_rounded)
                  : (e.isEarly ? Icons.alarm_on_rounded : Icons.mosque_rounded),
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
          Text('${positive ? '+' : '−'}${e.points.abs()}',
              style: t.titleMedium?.copyWith(color: positive ? p.success : p.danger)),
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
  Widget build(BuildContext context) =>
      FadeTransition(opacity: Tween(begin: 0.55, end: 1.0).animate(_c), child: widget.child);
}
