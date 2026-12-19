import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../design/theme.dart';
import '../design/tokens.dart';
import '../features/auth/welcome_screen.dart';
import '../features/intro/fajr_intro.dart';
import 'app_scope.dart';
import '../core/api/models.dart';
import 'shell.dart';
import 'checkin_engine.dart';
import 'service_gate.dart';

/// Root widget: theme (follows the system light/dark setting), Arabic RTL, and the
/// session gate that restores the last sign-in instantly (works offline).
class FajrApp extends StatelessWidget {
  final AppServices services;
  final bool restoreSession;

  /// Plays the logo transition on launch. Off by default in tests (they pass
  /// restoreSession: false); can be forced on to test the intro itself.
  final bool? showIntro;

  const FajrApp({super.key, required this.services, this.restoreSession = true, this.showIntro});

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: services,
      child: MaterialApp(
        title: 'رجال الفجر',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: FajrTheme.build(Brightness.light),
        darkTheme: FajrTheme.build(Brightness.dark),
        themeMode: ThemeMode.system,
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: FajrPalette.of(context).background,
            ),
            child: restoreSession && services.checkin is DeviceCheckinEngine
                ? ServiceGate(engine: services.checkin as DeviceCheckinEngine, child: child!)
                : child!,
          );
        },
        home: SessionGate(restore: restoreSession, intro: showIntro ?? restoreSession),
      ),
    );
  }
}

class SessionGate extends StatefulWidget {
  final bool restore;
  final bool intro;
  const SessionGate({super.key, this.restore = true, this.intro = false});

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  final _markKey = GlobalKey(debugLabel: 'launch mark');
  bool _loading = true;
  late bool _introVisible = widget.intro;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Changing the system setting later must never replay the launch screen.
    if (Motion.reduced(context)) _introVisible = false;
  }

  Future<void> _boot() async {
    final services = AppScope.of(context);
    if (widget.restore && services.session.session == null) {
      final s = await services.backend.restoreSession();
      if (s != null) {
        services.session.set(s);
        // Refresh quietly in the background (offline pack, streak, points).
        // Guard against restoring a session if the user logged out while refresh was in flight.
        services.backend.refreshSession(s).then((updated) {
          if (services.session.session?.userId == s.userId) {
            services.session.set(updated);
          }
        }).catchError((Object error) async {
          if (error is BackendException && error.status == 401 && services.session.session?.token == s.token) {
            services.session.set(null);
            await services.backend.logout();
          }
        });
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    return ListenableBuilder(
      listenable: services.session,
      builder: (context, _) {
        final current = services.session.session;
        final opening = _introVisible;
        final Widget child;
        if (_loading) {
          child = ColoredBox(
            key: const ValueKey('splash'),
            color: FajrIntro.background,
            child: opening
                ? null
                : const Center(child: SizedBox.square(dimension: FajrIntro.initialSize, child: DawnSymbol(progress: 0))),
          );
        } else if (current == null) {
          child = WelcomeScreen(key: const ValueKey('welcome'), markKey: opening ? null : _markKey);
        } else {
          child = AppShell(key: ValueKey('shell-${current.userId}'));
        }
        final gate = AnimatedSwitcher(
          // During launch only the overlay animates. The destination stays fixed.
          duration: opening ? Duration.zero : Motion.of(context, const Duration(milliseconds: 420)),
          switchInCurve: Motion.enter,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: c),
          ),
          child: child,
        );
        return Stack(fit: StackFit.expand, children: [
          ExcludeFocus(excluding: opening, child: ExcludeSemantics(excluding: opening, child: gate)),
          if (opening)
            FajrIntro(
              toWelcome: current == null,
              markKey: _markKey,
              ready: !_loading,
              onDone: () => setState(() => _introVisible = false),
            ),
        ]);
      },
    );
  }
}
