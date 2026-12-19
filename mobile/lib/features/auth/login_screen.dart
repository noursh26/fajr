import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../face/face_scan_screen.dart';
import 'auth_action.dart';

enum _LoginStage { identify, pin }

/// Sign in in two short steps: who you are (username, or your face), then your PIN.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  _LoginStage _stage = _LoginStage.identify;
  FaceCapture? _face;
  String _pin = '';
  String? _error;
  int _shake = 0;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  void _toPin() {
    if (_busy || _stage != _LoginStage.identify) return;
    if (_username.text.trim().length < 3) {
      setState(() => _error = 'اكتب اسم المستخدم كما وصلك عند إنشاء الحساب');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _face = null;
      _stage = _LoginStage.pin;
    });
  }

  Future<void> _useFace() async {
    final capture = await context.services.scanFace(context, mode: FaceScanMode.verify, title: 'الدخول بالوجه');
    if (capture == null || !mounted) return;
    setState(() {
      _face = capture;
      _error = null;
      _stage = _LoginStage.pin;
    });
  }

  Future<void> _submit(String pin) async {
    if (_busy) return;
    final services = context.services;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = _face != null
          ? await services.backend.loginWithFace(face: _face!, pin: pin)
          : await services.backend.loginWithPin(identifier: _username.text, pin: pin);
      HapticFeedback.mediumImpact();
      services.session.set(session);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on BackendException catch (e) {
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _pin = '';
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        leadingWidth: 44 + Gap.screen,
        leading: Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.screen),
          child: Center(child: FajrBackButton(onPressed: () {
          if (_busy) return;
          if (_stage == _LoginStage.pin) {
            setState(() {
              _stage = _LoginStage.identify;
              _face = null;
              _pin = '';
              _error = null;
            });
          } else {
            Navigator.of(context).maybePop();
          }
        })),
        ),
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 320)),
          switchInCurve: Motion.enter,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(-0.06, 0), end: Offset.zero).animate(a), child: child),
          ),
          child: _stage == _LoginStage.identify ? _identify(p, t) : _pinStage(p, t),
        ),
      ),
    );
  }

  Widget _identify(FajrPalette p, TextTheme t) {
    return ListView(
      key: const ValueKey('identify'),
      padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
      children: [
        FadeSlideIn(child: Text('أهلاً بعودتك', style: t.displaySmall)),
        const SizedBox(height: Gap.xs),
        FadeSlideIn(index: 1, child: Text('اكتب اسم المستخدم، ثم رمزك السري.', style: t.bodyLarge?.copyWith(color: p.secondaryLabel))),
        const SizedBox(height: Gap.xl),
        FadeSlideIn(
          index: 2,
          child: FajrTextField(
            controller: _username,
            label: 'اسم المستخدم',
            hint: 'مثال: mohammad.a.4821',
            icon: Icons.alternate_email_rounded,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.visiblePassword,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _toPin(),
            onChanged: (_) { if (_error != null) setState(() => _error = null); },
            error: _error,
          ),
        ),
        const SizedBox(height: Gap.lg),
        AuthAction.login.transition(
          context,
          FajrButton(label: 'التالي', icon: Icons.arrow_forward_rounded, onPressed: _toPin),
        ),
        const SizedBox(height: Gap.xl),
        FadeSlideIn(
          index: 4,
          child: Row(children: [
            Expanded(child: Divider(color: p.separator)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.sm), child: Text('أو', style: t.bodySmall)),
            Expanded(child: Divider(color: p.separator)),
          ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 5,
          child: FajrButton.tinted(label: 'الدخول بالوجه', icon: Icons.face_rounded, onPressed: _useFace),
        ),
      ],
    );
  }

  Widget _pinStage(FajrPalette p, TextTheme t) {
    final who = _face != null ? 'تم التقاط وجهك' : _username.text.trim().toLowerCase();
    return Column(
      key: const ValueKey('pin'),
      children: [
        const SizedBox(height: Gap.md),
        Text('أدخل رمزك السري', style: t.headlineMedium),
        const SizedBox(height: Gap.xs),
        Directionality(
          textDirection: _face != null ? TextDirection.rtl : TextDirection.ltr,
          child: Text(who, style: t.bodyMedium),
        ),
        const Spacer(),
        PinPad(
          value: _pin,
          shakeTrigger: _shake,
          error: _error,
          onChanged: (v) {
            if (_busy) return;
            setState(() {
              _pin = v;
              _error = null;
            });
            if (v.length == 4) _submit(v);
          },
        ),
        const SizedBox(height: Gap.md),
        SizedBox(height: 28, child: _busy ? const CircularProgressIndicator.adaptive() : null),
        const Spacer(),
      ],
    );
  }
}

/// RTL-aware back button with a 44pt target.
class FajrBackButton extends StatelessWidget {
  final VoidCallback onPressed;
  const FajrBackButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FajrIconButton(icon: Icons.arrow_back_rounded, onPressed: onPressed, semanticLabel: 'رجوع'),
    );
  }
}
