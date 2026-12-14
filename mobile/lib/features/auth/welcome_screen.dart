import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../core/passkey/passkey_service.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/scene.dart';
import '../../design/tokens.dart';
import 'login_screen.dart';
import 'register_flow.dart';

/// First screen: the dawn rises behind the name, then two clear choices.
/// If this phone holds a passkey, a one-tap "continue as …" button leads.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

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

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: Gap.lg),
                    FajrScene(phase: ScenePhase.open, image: BrandArt.welcome, height: (c.maxHeight * 0.35).clamp(150, 300)),
                    const SizedBox(height: Gap.lg),
                    FadeSlideIn(index: 2, child: Text('رجال الفجر', textAlign: TextAlign.center, style: t.displaySmall)),
                    const SizedBox(height: Gap.xs),
                    FadeSlideIn(
                      index: 3,
                      child: Text(
                        'على الفجر منلتقي.\nسجّل حضورك داخل المسجد حتى دون إنترنت.',
                        textAlign: TextAlign.center,
                        style: t.bodyLarge?.copyWith(color: p.secondaryLabel),
                      ),
                    ),
                    SizedBox(height: c.maxHeight < 700 ? Gap.lg : Gap.xl),
                    if (_passkey != null) ...[
                      FadeSlideIn(
                        index: 4,
                        child: FajrButton(
                          label: 'متابعة باسم ${_passkey!.displayName}',
                          icon: Icons.fingerprint_rounded,
                          loading: _passkeyBusy,
                          onPressed: _passkeyBusy ? null : _signInWithPasskey,
                        ),
                      ),
                      AnimatedSize(
                        duration: Motion.of(context, Motion.medium),
                        curve: Motion.enter,
                        child: _passkeyError == null
                            ? const SizedBox(width: double.infinity)
                            : Padding(
                                padding: const EdgeInsets.only(top: Gap.xs),
                                child: Text(_passkeyError!, textAlign: TextAlign.center, style: TextStyle(color: p.danger, fontSize: 13, fontWeight: FontWeight.w700)),
                              ),
                      ),
                      const SizedBox(height: Gap.sm),
                    ],
                    FadeSlideIn(
                      index: 5,
                      child: _passkey == null
                          ? FajrButton(label: 'إنشاء حساب جديد', icon: Icons.person_add_alt_1_rounded, onPressed: () => _push(const RegisterFlow()))
                          : FajrButton.tinted(label: 'إنشاء حساب جديد', icon: Icons.person_add_alt_1_rounded, onPressed: () => _push(const RegisterFlow())),
                    ),
                    const SizedBox(height: Gap.sm),
                    FadeSlideIn(
                      index: 6,
                      child: FajrButton.tinted(label: 'لدي حساب — تسجيل الدخول', icon: Icons.login_rounded, onPressed: () => _push(const LoginScreen())),
                    ),
                    const SizedBox(height: Gap.lg),
                    FadeSlideIn(
                      index: 7,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.verified_user_rounded, size: 16, color: p.secondaryLabel),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text('نحفظ بصمة رقمية مشفّرة دون صور الوجه.',
                                textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: p.secondaryLabel)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: Gap.lg),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
