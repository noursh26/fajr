import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../core/passkey/passkey_service.dart';
import '../../design/components.dart';
import '../../design/scene.dart';
import '../../design/tokens.dart';
import '../intro/fajr_intro.dart';
import 'auth_action.dart';
import 'login_screen.dart';
import 'register_flow.dart';

/// A full-width mosque photograph fades into the shared launch mark.
/// If this phone holds a passkey, a one-tap "continue as …" button leads.
class WelcomeScreen extends StatefulWidget {
  final Key? markKey;
  const WelcomeScreen({super.key, this.markKey = const ValueKey('welcome-mark')});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  StoredPasskey? _passkey;
  bool _passkeyBusy = false;
  String? _passkeyError;

  @override
  void initState() {
    super.initState();
    _loadPasskey();
  }

  Future<void> _loadPasskey() async {
    final stored = await context.services.passkeys.vault.stored();
    if (mounted) setState(() => _passkey = stored);
  }

  Future<void> _signInWithPasskey() async {
    final services = context.services;
    setState(() {
      _passkeyBusy = true;
      _passkeyError = null;
    });
    try {
      final session = await services.passkeys.signIn();
      services.session.set(session);
    } on BackendException catch (e) {
      if (!mounted) return;
      setState(() => _passkeyError = e.code == 'CANCELLED' ? null : e.message);
      if (e.code == 'PASSKEY_FAILED') await _loadPasskey();
    } finally {
      if (mounted) setState(() => _passkeyBusy = false);
    }
  }

  void _push(Widget page) {
    if (ModalRoute.isCurrentOf(context) != true) return;
    // Keep the native back gesture on iOS.
    if (!Motion.reduced(context) && Theme.of(context).platform == TargetPlatform.iOS) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
      return;
    }
    final duration = Motion.of(context, const Duration(milliseconds: 430));
    Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (context, progress, _, child) {
        // Clear the outgoing labels before revealing the form. The shared
        // button travels above both pages for the full duration.
        final cover = progress.drive(CurveTween(curve: const Interval(0, .46, curve: Curves.easeInOut)));
        final reveal = progress.drive(CurveTween(curve: const Interval(.34, 1, curve: Curves.easeOutCubic)));
        return Stack(fit: StackFit.expand, children: [
          FadeTransition(opacity: cover, child: ColoredBox(color: FajrPalette.of(context).background)),
          FadeTransition(opacity: reveal, child: child),
        ]);
      },
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final photo = Theme.of(context).brightness == Brightness.dark ? BrandArt.sanctuary : BrandArt.welcome;
    return Scaffold(
      backgroundColor: p.background,
      body: LayoutBuilder(builder: (context, c) {
        final h = c.maxHeight;
        final mark = DawnSymbol.extent(h);
        final top = DawnSymbol.top(h);
        return SingleChildScrollView(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          child: Stack(children: [
            Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: (top + mark * 1.65).floorToDouble(),
                child: ExcludeSemantics(
                    child: Stack(fit: StackFit.expand, children: [
                  Image.asset(photo, fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true),
                  DecoratedBox(
                      decoration: BoxDecoration(
                          gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .38, .63, .84, .975],
                    colors: [
                      p.background.withValues(alpha: .06),
                      p.background.withValues(alpha: 0),
                      p.background.withValues(alpha: .34),
                      p.background.withValues(alpha: .94),
                      p.background
                    ],
                  ))),
                ]))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(height: top),
                Center(
                    child: SizedBox.square(
                        dimension: mark,
                        child: widget.markKey == null ? null : DawnSymbol(key: widget.markKey, progress: 1))),
                const SizedBox(height: Gap.sm),
                Text('رجال الفجر',
                    textAlign: TextAlign.center, style: t.displaySmall?.copyWith(fontSize: 35, height: 1.38)),
                const SizedBox(height: Gap.xs),
                Text('سجّل حضورك في المسجد\nحتى بدون إنترنت.',
                    textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: p.secondaryLabel)),
                SizedBox(height: (h * .052).clamp(20.0, 56.0)),
                if (_passkey != null) ...[
                  FajrButton(
                      label: 'متابعة باسم ${_passkey!.displayName}',
                      icon: Icons.fingerprint_rounded,
                      loading: _passkeyBusy,
                      onPressed: _passkeyBusy ? null : _signInWithPasskey),
                  if (_passkeyError != null)
                    Padding(
                        padding: const EdgeInsets.only(top: Gap.xs),
                        child: Text(_passkeyError!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: p.danger, fontSize: 13, fontWeight: FontWeight.w700))),
                  const SizedBox(height: Gap.sm),
                ],
                AuthAction.register.transition(
                  context,
                  FajrButton(
                    label: 'إنشاء حساب جديد',
                    style: _passkey == null ? FajrButtonStyle.filled : FajrButtonStyle.tinted,
                    icon: Icons.arrow_forward_rounded,
                    onPressed: () => _push(const RegisterFlow()),
                  ),
                ),
                const SizedBox(height: Gap.sm),
                AuthAction.login.transition(
                  context,
                  FajrButton.plain(
                      label: 'لدي حساب — تسجيل الدخول', expand: true, onPressed: () => _push(const LoginScreen())),
                ),
                const SizedBox(height: Gap.lg),
                Text('نحفظ بصمة رقمية مشفّرة دون صور الوجه.',
                    textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: p.secondaryLabel)),
                const SizedBox(height: Gap.lg),
              ]),
            ),
          ]),
        );
      }),
    );
  }
}
