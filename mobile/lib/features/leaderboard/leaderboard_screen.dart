import 'package:material_ui/material_ui.dart';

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
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    final api = context.services.backend;
    final scope = _scope;
    setState(() {
      _loading = true;
      _error = null;
    });
    if (!_cache.containsKey(scope)) {
      final last = await api.cachedLeaderboard(scope);
      if (!mounted || request != _request) return;
      if (last != null) setState(() => _cache[scope] = last);
    }
    try {
      final list = await api.fetchLeaderboard(scope);
      if (mounted && request == _request) setState(() => _cache[scope] = list);
    } on BackendException catch (e) {
      if (mounted && request == _request) setState(() => _error = e.message);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = _cache[_scope];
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
                if (_error != null && list != null) RefreshNotice(retry: _load),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.medium),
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
      return EmptyState(icon: Icons.wifi_off_rounded, title: 'تعذّر تحميل الترتيب', message: _error!, actionLabel: 'إعادة المحاولة', onAction: _load);
    }
    if (list == null || _loading && list.isEmpty) {
      return const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator.adaptive()));
    }
    if (list.isEmpty) {
      return const EmptyState(icon: Icons.emoji_events_rounded, title: 'لا يوجد ترتيب بعد', message: 'يبدأ الترتيب مع أول حضور معتمد هذا الموسم.');
    }
    final top = list.take(3).toList();
    final rest = list.skip(3).toList();
    final meIndex = list.indexWhere((e) => e.isMe);
    final leader = list.first.points;
    return Column(children: [
      if (meIndex >= 0) ...[
        FadeSlideIn(child: _MyStanding(me: list[meIndex], ahead: meIndex > 0 ? list[meIndex - 1] : null)),
        const SizedBox(height: Gap.lg),
      ],
      _Podium(top: top),
      const SizedBox(height: Gap.lg),
      for (var i = 0; i < rest.length; i++)
        FadeSlideIn(
          index: i < 10 ? i : 10,
          child: Padding(
            padding: const EdgeInsets.only(bottom: Gap.xs),
            child: _Row(e: rest[i], share: leader <= 0 ? 0 : rest[i].points / leader, order: i),
          ),
        ),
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

/// Where I stand, and what it takes to move up one place.
class _MyStanding extends StatelessWidget {
  final LeaderEntry me;
  final LeaderEntry? ahead;
  const _MyStanding({required this.me, required this.ahead});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final a = ahead;
    final gap = a == null ? 0 : a.points - me.points + 1;
    return FajrCard(
      color: p.accentSoft,
      padding: const EdgeInsets.all(Gap.md),
      child: Row(children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.accent, width: 3)),
          alignment: Alignment.center,
          child: FittedBox(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: AnimatedNumber(value: me.rank, duration: const Duration(milliseconds: 1000), style: t.headlineMedium?.copyWith(color: p.accentText)),
            ),
          ),
        ),
        const SizedBox(width: Gap.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a == null ? 'أنت في الصدارة' : 'ترتيبك ${me.rank}', style: t.titleMedium),
            const SizedBox(height: 2),
            Text(
              a == null ? 'حافظ على سلسلتك لتبقى أولاً' : '$gap نقطة لتتجاوز ${a.name}',
              style: t.bodySmall?.copyWith(color: p.label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        AnimatedNumber(value: me.points, style: t.titleLarge?.copyWith(color: p.accentText, fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  final LeaderEntry e;

  /// Points as a share of the leader's, drawn as a bar that fills in.
  final double share;
  final int order;
  const _Row({required this.e, required this.share, required this.order});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final row = Row(children: [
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
      ]);
    final bar = Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: share.clamp(0.0, 1.0)),
          duration: Motion.of(context, Duration(milliseconds: 700 + 40 * (order < 10 ? order : 10))),
          curve: Motion.enter,
          builder: (_, v, __) => LinearProgressIndicator(
            value: v,
            minHeight: 4,
            backgroundColor: p.label.withValues(alpha: 0.06),
            color: e.isMe ? p.accent : p.accent.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
    return FajrCard(
      radius: Radii.tile,
      color: e.isMe ? p.accentSoft : null,
      padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
      child: Column(children: [row, bar]),
    );
  }
}
