import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/theme/fajr_brand_theme.dart';
import '../checkin/live_face_camera_screen.dart';
import 'register_screen.dart';

/// Brand-Kit Architectural Dawn Login Screen (`mobile-fajr-sanctuary.jpg` + `lockup-light.png`).
/// Works with Username / Short Code + PIN — plus guided Self-Registration with Unique Live Face Check!
class LoginScreen extends StatefulWidget {
  final AuthSessionService authService;
  final BleTokenService crypto;
  final void Function(UserSession session) onLoggedIn;

  const LoginScreen({
    super.key,
    required this.authService,
    required this.crypto,
    required this.onLoggedIn,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _identifierCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final platform = Platform.isIOS ? 'ios' : 'android';
      final session = await widget.authService.loginWithPin(
        identifier: _identifierCtrl.text,
        pin: _pinCtrl.text,
        platform: platform,
      );
      HapticFeedback.heavyImpact();
      widget.onLoggedIn(session);
    } catch (_) {
      HapticFeedback.vibrate();
      setState(() {
        _error =
            'تأكد من اسم المستخدم أو الكود ورمز الـ PIN واتصالك بالإنترنت لأول مرة.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submitFaceLogin() async {
    final pin = _pinCtrl.text.trim();
    if (pin.length < 4 || pin.length > 6 || int.tryParse(pin) == null) {
      HapticFeedback.vibrate();
      setState(() {
        _error = 'أدخل رمز PIN الخاص بك (4–6 أرقام) أولاً ثم اضغط الدخول بالوجه.';
      });
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _error = null);

    final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
      MaterialPageRoute(
        builder: (_) => LiveFaceCameraScreen(
          crypto: widget.crypto,
          promptTitle: 'الدخول السريع ببصمة الوجه الفريدة',
          isSelfCheck: false,
        ),
      ),
    );
    if (outcome == null || !mounted) return;

    setState(() => _loading = true);
    try {
      final platform = Platform.isIOS ? 'ios' : 'android';
      final session = await widget.authService.loginWithUniqueFace(
        faceEmbedding: outcome.embedding,
        livenessScore: outcome.livenessScore,
        pin: pin,
        platform: platform,
      );
      HapticFeedback.heavyImpact();
      widget.onLoggedIn(session);
    } on RegistrationException catch (e) {
      HapticFeedback.vibrate();
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      HapticFeedback.vibrate();
      if (mounted) {
        setState(() => _error = 'تعذّر تسجيل الدخول بالوجه — حاول مجدداً.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _identifierCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FajrColors.night,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Real Generated Islamic Dawn Architectural Sanctuary Background
          Image.asset(
            'assets/brand/mobile-fajr-sanctuary.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(color: FajrColors.night),
          ),
          // Calibrated Dawn Twilight Gradient Overlay for crisp AAA text contrast
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  FajrColors.night.withValues(alpha: 0.90),
                  FajrColors.night.withValues(alpha: 0.72),
                  FajrColors.night.withValues(alpha: 0.94),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Official Brand Lockup + Tagline
                    Align(
                      alignment: Alignment.centerRight,
                      child: Image.asset(
                        'assets/brand/lockup-light.png',
                        height: 46,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.mosque_rounded,
                          size: 44,
                          color: FajrColors.amber,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'رجال الفجر',
                      style: TextStyle(
                        fontFamily: 'NotoSansArabic',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: FajrColors.amber,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'على الفجر منلتقي.',
                      style: TextStyle(
                        fontFamily: 'NotoKufiArabic',
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        color: FajrColors.ivory,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'سجّل دخولك مرة واحدة بالمنزل، ثم يعمل التطبيق 100% أوفلاين داخل المسجد.',
                      style: TextStyle(
                        fontSize: 14,
                        color: FajrColors.mutedOnDark,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 26),

                    // Slate Brand Login Panel (`24px` radius)
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: FajrColors.slate.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: FajrColors.ivory.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _identifierCtrl,
                            style: const TextStyle(color: FajrColors.ivory),
                            decoration: InputDecoration(
                              labelText: 'اسم المستخدم أو الكود القصير',
                              labelStyle: const TextStyle(color: FajrColors.mutedOnDark),
                              prefixIcon: const Icon(
                                Icons.person_outline_rounded,
                                color: FajrColors.amber,
                              ),
                              filled: true,
                              fillColor: FajrColors.night.withValues(alpha: 0.72),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: FajrColors.amber,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _pinCtrl,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: FajrColors.ivory),
                            decoration: InputDecoration(
                              labelText: 'رمز الدخول السري (PIN)',
                              labelStyle: const TextStyle(color: FajrColors.mutedOnDark),
                              prefixIcon: const Icon(
                                Icons.lock_outline_rounded,
                                color: FajrColors.amber,
                              ),
                              filled: true,
                              fillColor: FajrColors.night.withValues(alpha: 0.72),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: FajrColors.amber,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: FajrColors.actionNeeded,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                _error!,
                                style: const TextStyle(
                                  color: FajrColors.night,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          FajrPressScale(
                            heavyHaptic: true,
                            onTap: _loading ? null : _submit,
                            child: Container(
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: FajrColors.amber,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: _loading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: FajrColors.night,
                                      ),
                                    )
                                  : const Text(
                                      'دخول وتجهيز بيانات المسجد',
                                      style: TextStyle(
                                        fontFamily: 'NotoSansArabic',
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: FajrColors.night,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FajrPressScale(
                            onTap: _loading ? null : _submitFaceLogin,
                            child: Container(
                              height: 48,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: FajrColors.present.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: FajrColors.present.withValues(alpha: 0.45),
                                ),
                              ),
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.face_retouching_natural_rounded,
                                    size: 19,
                                    color: FajrColors.present,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'الدخول بالوجه الفريد + PIN',
                                    style: TextStyle(
                                      fontFamily: 'NotoSansArabic',
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: FajrColors.present,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FajrPressScale(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => RegisterScreen(
                                    authService: widget.authService,
                                    crypto: widget.crypto,
                                    onRegistered: widget.onLoggedIn,
                                  ),
                                ),
                              );
                            },
                            child: Container(
                              height: 50,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: FajrColors.night.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: FajrColors.amber.withValues(alpha: 0.45),
                                ),
                              ),
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.person_add_alt_1_rounded,
                                    size: 19,
                                    color: FajrColors.amber,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'إنشاء حساب جديد (بالتحقق الحي للوجه)',
                                    style: TextStyle(
                                      fontFamily: 'NotoSansArabic',
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: FajrColors.ivory,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
