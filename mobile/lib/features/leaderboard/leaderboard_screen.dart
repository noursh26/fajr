import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';

class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  String _scope = 'mosque';
  final Map<String, List<LeaderEntry>> _cache = {};
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    if (!force && _cache.containsKey(_scope)) return;
    final scope = _scope;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await context.services.backend.fetchLeaderboard(scope);
      if (mounted) setState(() => _cache[scope] = list);
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = _cache[_scope];
    return RefreshIndicator.adaptive(
      onRefresh: () => _load(force: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, 120),
              sliver: SliverList.list(children: [
                Text('الترتيب', style: t.displaySmall),
                const SizedBox(height: Gap.md),
                FajrSegmented<String>(
                  segments: const [('mosque', 'مسجدي'), ('global', 'كل الطلاب'), ('mosques', 'المساجد')],
                  value: _scope,
                  onChanged: (v) {
                    setState(() => _scope = v);
                    _load();
                  },
                ),
                const SizedBox(height: Gap.lg),
                AnimatedSwitcher(
                  duration: Motion.of(context, const Duration(milliseconds: 300)),
                  switchInCurve: Motion.enter,
                  child: KeyedSubtree(
                    key: ValueKey('$_scope-${list?.length}-$_error'),
                    child: _body(list),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(List<LeaderEntry>? list) {
    if (list == null && _error != null) {
      return EmptyState(icon: Icons.wifi_off_rounded, title: 'تعذّر تحميل الترتيب', message: _error!, actionLabel: 'إعادة المحاولة', onAction: () => _load(force: true));
    }
    if (list == null || _loading && list.isEmpty) {
      return const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator.adaptive()));
    }
    if (list.isEmpty) {
      return const EmptyState(icon: Icons.emoji_events_rounded, title: 'لا يوجد ترتيب بعد', message: 'يبدأ الترتيب مع أول حضور معتمد هذا الموسم.');
    }
    final top = list.take(3).toList();
    final rest = list.skip(3).toList();
    return Column(children: [
      _Podium(top: top),
      const SizedBox(height: Gap.lg),
      for (var i = 0; i < rest.length; i++)
        FadeSlideIn(index: i, child: Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: _Row(e: rest[i]))),
    ]);
  }
}

class _Podium extends StatelessWidget {
  final List<LeaderEntry> top;
  const _Podium({required this.top});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final heights = [132.0, 104.0, 88.0];
    final colors = [p.accent, p.info, p.success];
    // Visual order: 2nd, 1st, 3rd.
    final order = [if (top.length > 1) 1, 0, if (top.length > 2) 2];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final i in order)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(children: [
                PopIn(
                  delay: Duration(milliseconds: 120 * (2 - i)),
                  child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                    InitialsAvatar(name: top[i].name, size: i == 0 ? 64 : 52),
                    if (i == 0) Positioned(top: -18, child: Icon(Icons.workspace_premium_rounded, color: p.accent, size: 26)),
                  ]),
                ),
                const SizedBox(height: Gap.xs),
                Text(top[i].name, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                AnimatedNumber(value: top[i].points, suffix: ' نقطة', style: t.bodySmall),
                const SizedBox(height: Gap.xs),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: heights[i]),
                  duration: Motion.of(context, Duration(milliseconds: 700 + 120 * (2 - i))),
                  curve: Motion.enter,
                  builder: (_, h, __) => Container(
                    height: h,
                    decoration: ShapeDecoration(
                      color: colors[i].withValues(alpha: top[i].isMe ? 0.45 : 0.22),
                      shape: continuous(Radii.tile),
                    ),
                    alignment: Alignment.topCenter,
                    padding: const EdgeInsets.only(top: Gap.sm),
                    child: Text('${top[i].rank}', style: t.headlineMedium),
                  ),
                ),
              ]),
            ),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final LeaderEntry e;
  const _Row({required this.e});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return FajrCard(
      radius: Radii.tile,
      color: e.isMe ? p.accentSoft : null,
      padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
      child: Row(children: [
        SizedBox(width: 32, child: Text('${e.rank}', style: t.titleMedium?.copyWith(color: p.secondaryLabel))),
        InitialsAvatar(name: e.name, size: 40),
        const SizedBox(width: Gap.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.isMe ? '${e.name} (أنت)' : e.name, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (e.subtitle != null) Text(e.subtitle!, style: t.bodySmall, maxLines: 1),
          ]),
        ),
        if (e.streak > 0) ...[
          Icon(Icons.local_fire_department_rounded, size: 16, color: p.accentText),
          Text('${e.streak}', style: t.labelMedium),
          const SizedBox(width: Gap.sm),
        ],
        Text('${e.points}', style: t.titleMedium),
      ]),
    );
  }
}
