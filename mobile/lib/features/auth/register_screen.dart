import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/theme/fajr_brand_theme.dart';
import '../checkin/live_face_camera_screen.dart';

/// Guided Self-Registration Screen with:
/// 1. Mandatory Live Face Liveness + Global 1:N Anti-Duplicate-Face Guarantee
///    & AES-256-GCM Encrypted Unique Face ID on EVERY account.
/// 2. Mandatory Parent/Guardian Live Face Verification for ALL Minors (`child`, `middle`, `high`)
///    to prevent random / unauthorized minor account creation.
class RegisterScreen extends StatefulWidget {
  final AuthSessionService authService;
  final BleTokenService crypto;
  final void Function(UserSession session) onRegistered;

  const RegisterScreen({
    super.key,
    required this.authService,
    required this.crypto,
    required this.onRegistered,
  });

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _nameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _guardianNameCtrl = TextEditingController();
  final _guardianPhoneCtrl = TextEditingController();

  List<PublicMosqueOption> _mosques = const [];
  int? _selectedMosqueId;
  String _ageGroup = 'high';
  bool _consentAccepted = false;
  bool _loadingMosques = true;
  bool _submitting = false;

  FaceCaptureOutcome? _capturedFace;
  FaceCaptureOutcome? _capturedGuardianFace;
  String? _error;
  bool _isDuplicateFaceError = false;

  bool get _isMinor => _ageGroup != 'adult';

  @override
  void initState() {
    super.initState();
    _loadMosques();
  }

  Future<void> _loadMosques() async {
    setState(() {
      _loadingMosques = true;
      _error = null;
    });
    try {
      final list = await widget.authService.fetchPublicMosques();
      if (!mounted) return;
      setState(() {
        _mosques = list;
        if (list.isNotEmpty) _selectedMosqueId = list.first.id;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذّر تحميل قائمة المساجد — تأكد من اتصالك بالإنترنت وأعد المحاولة.';
      });
    } finally {
      if (mounted) setState(() => _loadingMosques = false);
    }
  }

  Future<void> _captureUniqueLiveFace() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _error = null;
      _isDuplicateFaceError = false;
    });

    final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
      MaterialPageRoute(
        builder: (_) => LiveFaceCameraScreen(
          crypto: widget.crypto,
          promptTitle: 'توثيق وجهك الفريد (معرّف مشفّر)',
          isSelfCheck: false,
        ),
      ),
    );

    if (outcome != null && mounted) {
      HapticFeedback.heavyImpact();
      setState(() {
        _capturedFace = outcome;
        if (_capturedGuardianFace != null &&
            widget.crypto.cosineSimilarity(
                  outcome.embedding,
                  _capturedGuardianFace!.embedding,
                ) >=
                0.72) {
          _capturedGuardianFace = null;
          _error =
              'يجب أن يكون وجه ولي الأمر مختلفاً عن وجه الطالب — يرجى إعادة تصوير ولي الأمر.';
        }
      });
    }
  }

  Future<void> _captureGuardianLiveFace() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _error = null;
      _isDuplicateFaceError = false;
    });

    final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
      MaterialPageRoute(
        builder: (_) => LiveFaceCameraScreen(
          crypto: widget.crypto,
          promptTitle: 'توثيق وجه ولي الأمر لإنشاء حساب القاصر',
          isSelfCheck: false,
        ),
      ),
    );

    if (outcome != null && mounted) {
      if (_capturedFace != null &&
          widget.crypto.cosineSimilarity(
                _capturedFace!.embedding,
                outcome.embedding,
              ) >=
              0.72) {
        HapticFeedback.vibrate();
        setState(() {
          _capturedGuardianFace = null;
          _error =
              'لا يمكن استخدام نفس وجه الطالب كوجه لولي الأمر — يرجى حضور ولي الأمر أمام الكاميرا.';
        });
        return;
      }

      HapticFeedback.heavyImpact();
      setState(() => _capturedGuardianFace = outcome);
    }
  }

  Future<void> _submitRegistration() async {
    final name = _nameCtrl.text.trim();
    final username = _usernameCtrl.text.trim();
    final pin = _pinCtrl.text.trim();
    final guardianName = _guardianNameCtrl.text.trim();

    if (name.length < 3) {
      setState(() => _error = 'يرجى إدخال اسمك الكامل (3 أحرف على الأقل).');
      return;
    }
    if (username.length < 3) {
      setState(() => _error = 'يرجى اختيار اسم مستخدم (3 أحرف أو أرقام على الأقل).');
      return;
    }
    if (pin.length < 4 || pin.length > 6 || int.tryParse(pin) == null) {
      setState(() => _error = 'رمز PIN يجب أن يتكون من 4 إلى 6 أرقام.');
      return;
    }
    if (_selectedMosqueId == null) {
      setState(() => _error = 'يرجى اختيار مسجدك أولاً.');
      return;
    }
    if (!_consentAccepted) {
      setState(
        () => _error =
            'يلزم تفعيل الموافقة على حفظ البصمة الرياضية المشفّرة للوجه كمعرّف فريد للحساب.',
      );
      return;
    }
    if (_capturedFace == null) {
      setState(
        () => _error = 'يرجى التقاط بصمة وجهك الحية أولاً لضمان أنه وجه جديد وفريد.',
      );
      return;
    }
    if (_isMinor) {
      if (guardianName.length < 3) {
        setState(() => _error = 'يلزم إدخال اسم ولي الأمر الكامل لتوثيق حساب القاصر.');
        return;
      }
      if (_capturedGuardianFace == null) {
        setState(
          () => _error =
              'يلزم التقاط وجه ولي الأمر أمام الكاميرا لإنشاء حساب لقاصر ومنع الحسابات العشوائية.',
        );
        return;
      }
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _submitting = true;
      _error = null;
      _isDuplicateFaceError = false;
    });

    try {
      final platform = Platform.isIOS ? 'ios' : 'android';
      final session = await widget.authService.registerWithUniqueFace(
        name: name,
        username: username,
        pin: pin,
        mosqueId: _selectedMosqueId!,
        ageGroup: _ageGroup,
        guardianName: _isMinor ? guardianName : null,
        guardianPhone: _guardianPhoneCtrl.text,
        guardianFaceEmbedding: _isMinor ? _capturedGuardianFace!.embedding : null,
        guardianLivenessScore:
            _isMinor ? _capturedGuardianFace!.livenessScore : null,
        platform: platform,
        faceEmbedding: _capturedFace!.embedding,
        livenessScore: _capturedFace!.livenessScore,
      );

      HapticFeedback.heavyImpact();
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onRegistered(session);
    } on RegistrationException catch (e) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isDuplicateFaceError = e.code == 'DUPLICATE_FACE_REGISTERED' ||
            e.code == 'DEVICE_ALREADY_REGISTERED';
      });
    } catch (_) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      setState(() {
        _error = 'تعذّر إتمام إنشاء الحساب — تأكد من الاتصال وحاول مجدداً.';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _usernameCtrl.dispose();
    _pinCtrl.dispose();
    _guardianNameCtrl.dispose();
    _guardianPhoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ageOptions = const [
      ('child', 'ابتدائي (قاصر)'),
      ('middle', 'إعدادي (قاصر)'),
      ('high', 'ثانوي (قاصر)'),
      ('adult', 'بالغ (+18)'),
    ];

    final readyToSubmit = _capturedFace != null &&
        _consentAccepted &&
        (!_isMinor || _capturedGuardianFace != null);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: FajrColors.night,
        appBar: AppBar(
          title: const Text('إنشاء حساب جديد'),
          backgroundColor: FajrColors.night,
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              'assets/brand/mobile-fajr-sanctuary.jpg',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  const ColoredBox(color: FajrColors.night),
            ),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    FajrColors.night.withValues(alpha: 0.94),
                    FajrColors.night.withValues(alpha: 0.87),
                    FajrColors.night.withValues(alpha: 0.97),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(
                      alignment: Alignment.centerRight,
                      child: FajrStatusPill(
                        label: 'بصمة وجه مشفّرة فريدة · توثيق ولي الأمر للقُصَّر',
                        backgroundColor: FajrColors.present,
                        icon: Icons.verified_user_rounded,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'انضم إلى رفقة الفجر',
                      style: TextStyle(
                        fontFamily: 'NotoKufiArabic',
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: FajrColors.ivory,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'تُحفظ بصمة رياضية مشفّرة (AES-256-GCM) للوجه كمعرّف فريد لحسابك دون حفظ أي صورة خام، مع اشتراط وجه ولي الأمر للقُصَّر.',
                      style: TextStyle(
                        fontSize: 13,
                        color: FajrColors.mutedOnDark,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Step 1: Account & Mosque Info
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: FajrColors.slate.withValues(alpha: 0.93),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: FajrColors.ivory.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '١. بيانات الحساب والمسجد',
                            style: TextStyle(
                              fontFamily: 'NotoKufiArabic',
                              fontSize: 15,
                              color: FajrColors.amber,
                            ),
                          ),
                          const SizedBox(height: 14),
                          _buildField(
                            controller: _nameCtrl,
                            label: 'الاسم الكامل',
                            icon: Icons.badge_outlined,
                          ),
                          const SizedBox(height: 12),
                          _buildField(
                            controller: _usernameCtrl,
                            label: 'اسم المستخدم (بالإنجليزية أو أرقام)',
                            icon: Icons.alternate_email_rounded,
                          ),
                          const SizedBox(height: 12),
                          _buildField(
                            controller: _pinCtrl,
                            label: 'رمز PIN السري (4 إلى 6 أرقام)',
                            icon: Icons.lock_outline_rounded,
                            obscure: true,
                            keyboardType: TextInputType.number,
                          ),
                          const SizedBox(height: 14),

                          // Mosque Picker
                          const Text(
                            'اختر مسجدك',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: FajrColors.ivory,
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (_loadingMosques)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: FajrColors.amber,
                                ),
                              ),
                            )
                          else if (_mosques.isEmpty)
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'لا توجد مساجد مضافة بعد — اطلب من المشرف إضافة المسجد أولاً.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: FajrColors.actionNeeded,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _loadMosques,
                                  child: const Text(
                                    'تحديث',
                                    style: TextStyle(color: FajrColors.amber),
                                  ),
                                ),
                              ],
                            )
                          else
                            DropdownButtonFormField<int>(
                              key: ValueKey(_selectedMosqueId),
                              initialValue: _selectedMosqueId,
                              isExpanded: true,
                              dropdownColor: FajrColors.night,
                              style: const TextStyle(
                                fontFamily: 'NotoSansArabic',
                                color: FajrColors.ivory,
                                fontSize: 14,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: FajrColors.night.withValues(alpha: 0.72),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                              items: _mosques
                                  .map(
                                    (m) => DropdownMenuItem<int>(
                                      value: m.id,
                                      child: Text('${m.name} (${m.city})'),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) =>
                                  setState(() => _selectedMosqueId = v),
                            ),

                          const SizedBox(height: 14),

                          // Age Group Pills
                          const Text(
                            'الفئة العمرية',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: FajrColors.ivory,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: ageOptions.map((opt) {
                              final selected = _ageGroup == opt.$1;
                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _ageGroup = opt.$1);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? FajrColors.amber
                                        : FajrColors.night.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(50),
                                  ),
                                  child: Text(
                                    opt.$2,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: selected
                                          ? FajrColors.night
                                          : FajrColors.ivory,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Step 2: Mandatory Live Unique Face ID Check
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: FajrColors.slate.withValues(alpha: 0.93),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: _capturedFace != null
                              ? FajrColors.present.withValues(alpha: 0.55)
                              : FajrColors.amber.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '٢. توثيق الوجه الفريد (معرّف الحساب المشفّر)',
                            style: TextStyle(
                              fontFamily: 'NotoKufiArabic',
                              fontSize: 15,
                              color: FajrColors.amber,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'نستخرج ونحفظ نسخة رياضية مشفّرة بـ AES-256-GCM كمعرّف فريد لوجهك لضمان عدم التكرار وسرعة المطابقة — بدون حفظ أي صورة خام نهائياً.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: FajrColors.mutedOnDark,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 12),

                          CheckboxListTile(
                            value: _consentAccepted,
                            onChanged: (v) =>
                                setState(() => _consentAccepted = v ?? false),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: FajrColors.amber,
                            checkColor: FajrColors.night,
                            title: const Text(
                              'أوافق على حفظ البصمة الرياضية المشفّرة للوجه كمعرّف فريد للحساب (دون حفظ أي صورة خام).',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: FajrColors.ivory,
                              ),
                            ),
                          ),

                          const SizedBox(height: 10),

                          if (_capturedFace != null) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: FajrStatusPill(
                                label:
                                    'تم التقاط وجه الطالب الحي (حيوية ${(_capturedFace!.livenessScore * 100).round()}%)',
                                backgroundColor: FajrColors.present,
                                icon: Icons.check_circle_rounded,
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],

                          FajrPressScale(
                            heavyHaptic: true,
                            onTap: _captureUniqueLiveFace,
                            child: Container(
                              height: 50,
                              decoration: BoxDecoration(
                                color: _capturedFace != null
                                    ? FajrColors.night
                                    : FajrColors.present,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.face_retouching_natural_rounded,
                                    color: _capturedFace != null
                                        ? FajrColors.present
                                        : FajrColors.night,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _capturedFace != null
                                        ? 'إعادة التقاط وجه صاحب الحساب'
                                        : 'فتح الكاميرا لتوثيق الوجه الفريد',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: _capturedFace != null
                                          ? FajrColors.present
                                          : FajrColors.night,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Step 3: Mandatory Guardian Live Face Verification for Minors (< 18)
                    if (_isMinor) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: FajrColors.slate.withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: _capturedGuardianFace != null
                                ? FajrColors.present.withValues(alpha: 0.6)
                                : FajrColors.amber.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              '٣. توثيق ولي الأمر (إلزامي للقُصَّر)',
                              style: TextStyle(
                                fontFamily: 'NotoKufiArabic',
                                fontSize: 15,
                                color: FajrColors.amber,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'لضمان عدم إنشاء حسابات عشوائية للقُصَّر، يُشترط إدخال اسم ولي الأمر وتوثيق وجهه مباشرة أمام الكاميرا.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: FajrColors.mutedOnDark,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildField(
                              controller: _guardianNameCtrl,
                              label: 'اسم ولي الأمر الكامل (الأب أو الوصي)',
                              icon: Icons.family_restroom_rounded,
                            ),
                            const SizedBox(height: 10),
                            _buildField(
                              controller: _guardianPhoneCtrl,
                              label: 'هاتف ولي الأمر (اختياري)',
                              icon: Icons.phone_outlined,
                              keyboardType: TextInputType.phone,
                            ),
                            const SizedBox(height: 12),
                            if (_capturedGuardianFace != null) ...[
                              Align(
                                alignment: Alignment.centerRight,
                                child: FajrStatusPill(
                                  label:
                                      'تم توثيق وجه ولي الأمر الحي (حيوية ${(_capturedGuardianFace!.livenessScore * 100).round()}%)',
                                  backgroundColor: FajrColors.present,
                                  icon: Icons.verified_rounded,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            FajrPressScale(
                              heavyHaptic: true,
                              onTap: _captureGuardianLiveFace,
                              child: Container(
                                height: 50,
                                decoration: BoxDecoration(
                                  color: _capturedGuardianFace != null
                                      ? FajrColors.night
                                      : FajrColors.amber,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.verified_user_outlined,
                                      color: _capturedGuardianFace != null
                                          ? FajrColors.present
                                          : FajrColors.night,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _capturedGuardianFace != null
                                          ? 'إعادة التقاط وجه ولي الأمر'
                                          : 'فتح الكاميرا لتوثيق وجه ولي الأمر',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: _capturedGuardianFace != null
                                            ? FajrColors.present
                                            : FajrColors.night,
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

                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: FajrColors.actionNeeded,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _error!,
                              style: const TextStyle(
                                color: FajrColors.night,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            if (_isDuplicateFaceError) ...[
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: () => Navigator.of(context).pop(),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: FajrColors.night,
                                  foregroundColor: FajrColors.amber,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: const Text('العودة لتسجيل الدخول بحسابك'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),

                    // Final Submit Button
                    FajrPressScale(
                      heavyHaptic: true,
                      onTap: _submitting ? null : _submitRegistration,
                      child: Container(
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: readyToSubmit
                              ? FajrColors.amber
                              : FajrColors.slate,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: FajrColors.night,
                                ),
                              )
                            : Text(
                                _isMinor
                                    ? 'إنشاء حساب القاصر بتوثيق ولي الأمر'
                                    : 'إنشاء الحساب وتوثيق الوجه الفريد',
                                style: TextStyle(
                                  fontFamily: 'NotoSansArabic',
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: readyToSubmit
                                      ? FajrColors.night
                                      : FajrColors.mutedOnDark,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool obscure = false,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: const TextStyle(color: FajrColors.ivory),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: FajrColors.mutedOnDark, fontSize: 13),
        prefixIcon: Icon(icon, color: FajrColors.amber, size: 20),
        filled: true,
        fillColor: FajrColors.night.withValues(alpha: 0.72),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: FajrColors.amber, width: 1.5),
        ),
      ),
    );
  }
}
