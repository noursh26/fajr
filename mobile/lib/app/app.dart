import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../design/tokens.dart';
import '../design/theme.dart';
import '../design/visuals.dart';
import '../features/auth/welcome_screen.dart';
import '../features/intro/fajr_intro.dart';
import 'app_scope.dart';
import 'shell.dart';

/// Root widget: theme (follows the system light/dark setting), Arabic RTL, and the
/// session gate that restores the last sign-in instantly (works offline).
class FajrApp extends StatelessWidget {
  final AppServices services;
  final bool restoreSession;

  /// Plays the "First Light" opening on launch. Off by default in tests (they pass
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
            child: child!,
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
  bool _loading = true;
  late bool _introVisible = widget.intro;

  @override
  void initState() {
    super.initState();
    _boot();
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
        }).catchError((_) {});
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
        final Widget child;
        if (_loading) {
          child = const _Splash(key: ValueKey('splash'));
        } else if (current == null) {
          child = const WelcomeScreen(key: ValueKey('welcome'));
        } else {
          child = AppShell(key: ValueKey('shell-${current.userId}'));
        }
        final gate = AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 420)),
          switchInCurve: Motion.enter,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: c),
          ),
          child: child,
        );
        // Respect "reduce motion": skip straight to the plain splash/app.
        if (!_introVisible || Motion.reduced(context)) return gate;
        return Stack(fit: StackFit.expand, children: [
          gate,
          FajrIntro(
            ready: !_loading,
            onDone: () {
              if (mounted) setState(() => _introVisible = false);
            },
          ),
        ]);
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash({super.key});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Scaffold(
      backgroundColor: p.background,
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const DawnHorizon(height: 220),
          const SizedBox(height: Gap.lg),
          Text('رجال الفجر', style: Theme.of(context).textTheme.headlineMedium),
        ],
      ),
    );
  }
}
