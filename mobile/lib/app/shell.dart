import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/tokens.dart';
import '../features/account/account_screen.dart';
import '../features/home/today_screen.dart';
import '../features/leaderboard/leaderboard_screen.dart';
import '../features/points/points_screen.dart';
import '../features/supervisor/supervisor_screen.dart';
import 'app_scope.dart';

class _Tab {
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final Widget Function() build;
  const _Tab(this.label, this.icon, this.activeIcon, this.build);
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
  final Set<int> _visited = {};

  List<_Tab> _tabs(bool supervisor) => [
        _Tab('اليوم', Icons.wb_twilight_outlined, Icons.wb_twilight_rounded, () => const TodayScreen()),
        _Tab('نقاطي', Icons.stars_outlined, Icons.stars_rounded, () => const PointsScreen()),
        _Tab('الترتيب', Icons.emoji_events_outlined, Icons.emoji_events_rounded, () => const LeaderboardScreen()),
        if (supervisor) _Tab('الإشراف', Icons.shield_outlined, Icons.shield_rounded, () => const SupervisorScreen()),
        _Tab('حسابي', Icons.person_outline_rounded, Icons.person_rounded, () => const AccountScreen()),
      ];

  @override
  Widget build(BuildContext context) {
    final session = context.services.session.session!;
    final tabs = _tabs(session.isSupervisor);
    if (_index >= tabs.length) _index = 0;
    _visited.add(_index);
    final p = FajrPalette.of(context);
    final reduced = Motion.reduced(context);

    return Scaffold(
      backgroundColor: p.background,
      extendBody: true,
      body: Stack(
        children: [
          for (var i = 0; i < tabs.length; i++)
            if (_visited.contains(i))
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: i != _index,
                  child: TickerMode(
                    enabled: i == _index,
                    child: AnimatedOpacity(
                      opacity: i == _index ? 1 : 0,
                      duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
                      curve: Motion.enter,
                      child: AnimatedSlide(
                        offset: i == _index ? Offset.zero : const Offset(0, 0.015),
                        duration: reduced ? Duration.zero : const Duration(milliseconds: 280),
                        curve: Motion.enter,
                        child: ExcludeSemantics(excluding: i != _index, child: tabs[i].build()),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
      bottomNavigationBar: FloatingTabBar(
        items: [for (final t in tabs) (t.label, t.icon, t.activeIcon)],
        index: _index,
        onChanged: (i) {
          if (i == _index) return;
          HapticFeedback.selectionClick();
          setState(() => _index = i);
        },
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
        height: 68,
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
                duration: Motion.of(context, const Duration(milliseconds: 380)),
                curve: Curves.easeOutBack,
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
                                  scale: i == index ? 1.08 : 1,
                                  duration: Motion.of(context, Motion.medium),
                                  curve: Curves.easeOutBack,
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
                                  child: Text(items[i].$1, maxLines: 1),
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
