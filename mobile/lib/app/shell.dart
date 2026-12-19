import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../design/tokens.dart';
import '../features/account/account_screen.dart';
import '../features/home/today_screen.dart';
import '../features/leaderboard/leaderboard_screen.dart';
import '../features/points/points_screen.dart';
import '../features/supervisor/supervisor_screen.dart';
import 'app_scope.dart';

class _Tab {
  final String id;
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final Widget Function() build;
  const _Tab(this.id, this.label, this.icon, this.activeIcon, this.build);
}

/// Signed-in shell: a floating, fully rounded tab bar (solid, no blur) over the tabs.
/// Tabs keep their state; switching cross-fades with a short rise.
class AppShell extends StatefulWidget {
  final int initialIndex;
  const AppShell({super.key, this.initialIndex = 0});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _index = widget.initialIndex;
  final Set<String> _visited = {};
  bool _hasSwitched = false;
  bool _isSupervisor = false;

  List<_Tab> _tabs(bool supervisor) => [
        _Tab('today', 'اليوم', Icons.wb_twilight_outlined, Icons.wb_twilight_rounded, () => TodayScreen(active: _index == 0)),
        _Tab('points', 'نقاطي', Icons.stars_outlined, Icons.stars_rounded, () => const PointsScreen()),
        _Tab('leaderboard', 'الترتيب', Icons.emoji_events_outlined, Icons.emoji_events_rounded, () => const LeaderboardScreen()),
        if (supervisor) _Tab('supervisor', 'الإشراف', Icons.shield_outlined, Icons.shield_rounded, () => const SupervisorScreen()),
        _Tab('account', 'حسابي', Icons.person_outline_rounded, Icons.person_rounded, () => const AccountScreen()),
      ];

  @override
  Widget build(BuildContext context) {
    final session = context.services.session.session;
    if (session != null) _isSupervisor = session.isSupervisor;
    final tabs = _tabs(_isSupervisor);
    if (_index >= tabs.length) _index = 0;
    _visited.add(tabs[_index].id);
    final p = FajrPalette.of(context);

    return Scaffold(
      backgroundColor: p.background,
      extendBody: true,
      body: Stack(
        children: [
          for (var i = 0; i < tabs.length; i++)
            if (_visited.contains(tabs[i].id))
              Positioned.fill(
                key: ValueKey(tabs[i].id),
                child: _TabPane(
                  active: i == _index,
                  animateIn: _hasSwitched,
                  child: tabs[i].build(),
                ),
              ),
        ],
      ),
      bottomNavigationBar: FloatingTabBar(
        items: [for (final t in tabs) (t.label, t.icon, t.activeIcon)],
        index: _index,
        onChanged: (i) {
          if (i == _index) return;
          FocusManager.instance.primaryFocus?.unfocus();
          HapticFeedback.selectionClick();
          setState(() {
            _hasSwitched = true;
            _index = i;
          });
        },
      ),
    );
  }
}

/// Hosts one visited tab so its state and scroll position survive tab switches.
/// Keeps [TickerMode] inside the transition so muting an inactive tab never freezes
/// its own exit fade, and moves the tab [Offstage] once faded out.
class _TabPane extends StatefulWidget {
  final bool active;
  final bool animateIn;
  final Widget child;

  const _TabPane({
    required this.active,
    required this.animateIn,
    required this.child,
  });

  @override
  State<_TabPane> createState() => _TabPaneState();
}

class _TabPaneState extends State<_TabPane> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 160),
    value: widget.active && !widget.animateIn ? 1.0 : 0.0,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _c,
    curve: Motion.enter,
    reverseCurve: Curves.easeOut,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.015),
    end: Offset.zero,
  ).animate(_curved);
  bool _initialized = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.active && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    if (_initialized) {
      if (_reduced && _c.isAnimating) _c.value = widget.active ? 1 : 0;
      return;
    }
    _initialized = true;
    if (widget.active && _c.value < 1.0) {
      if (_reduced) {
        _c.value = 1.0;
      } else {
        _c.forward();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _TabPane old) {
    super.didUpdateWidget(old);
    if (old.active == widget.active) return;
    if (_reduced) {
      _c.value = widget.active ? 1.0 : 0.0;
    } else if (widget.active) {
      _c.forward();
    } else {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.removeStatusListener(_onStatus);
    _curved.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offstage = !widget.active && _c.isDismissed;
    return Offstage(
      offstage: offstage,
      child: IgnorePointer(
        ignoring: !widget.active,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: ExcludeSemantics(
            excluding: !widget.active,
            child: FadeTransition(
              opacity: _curved,
              child: ColoredBox(
                color: FajrPalette.of(context).background,
                child: SlideTransition(
                  position: _slide,
                  child: TickerMode(
                    enabled: widget.active,
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FloatingTabBar extends StatelessWidget {
  final List<(String, IconData, IconData)> items;
  final int index;
  final ValueChanged<int> onChanged;

  const FloatingTabBar({super.key, required this.items, required this.index, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom > 0 ? bottom : 12),
      child: Container(
        height: 70,
        padding: const EdgeInsets.all(6),
        decoration: ShapeDecoration(
          color: p.surfaceRaised,
          shape: continuous(34, side: BorderSide(color: p.separator, width: 0.5)),
          shadows: [BoxShadow(color: p.shadow, blurRadius: 30, offset: const Offset(0, 10))],
        ),
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth / items.length;
          final rtl = Directionality.of(context) == TextDirection.rtl;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: Motion.of(context, Motion.medium),
                curve: Motion.move,
                top: 0,
                bottom: 0,
                left: rtl ? null : index * w,
                right: rtl ? index * w : null,
                width: w,
                child: Container(
                  decoration: ShapeDecoration(color: p.accentSoft, shape: continuous(28)),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Semantics(
                        selected: i == index,
                        button: true,
                        label: items[i].$1,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onChanged(i),
                          child: ExcludeSemantics(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AnimatedScale(
                                  scale: i == index ? 1.04 : 1,
                                  duration: Motion.of(context, Motion.medium),
                                  curve: Motion.move,
                                  child: Icon(i == index ? items[i].$3 : items[i].$2,
                                      size: 24, color: i == index ? p.accentText : p.secondaryLabel),
                                ),
                                const SizedBox(height: 2),
                                AnimatedDefaultTextStyle(
                                  duration: Motion.of(context, Motion.fast),
                                  style: TextStyle(
                                    fontFamily: 'NotoSansArabic', fontFamilyFallback: const ['Roboto'],
                                    fontSize: 11.5,
                                    height: 1.2,
                                    fontWeight: FontWeight.w700,
                                    color: i == index ? p.accentText : p.secondaryLabel,
                                  ),
                                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(items[i].$1, maxLines: 1)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        }),
      ),
    );
  }
}
