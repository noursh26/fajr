import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../core/auth/username_suggester.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../face/face_scan_screen.dart';
import 'auth_action.dart';
import 'login_screen.dart' show FajrBackButton;

enum RegStep { name, age, mosque, pin, pinConfirm, face, guardian, review }

const ageGroups = [
  ('child', '10 سنوات أو أقل', 'المرحلة الابتدائية', Icons.child_care_rounded),
  ('middle', 'من 11 إلى 14 سنة', 'المرحلة الإعدادية', Icons.school_rounded),
  ('high', 'من 15 إلى 17 سنة', 'المرحلة الثانوية', Icons.auto_stories_rounded),
  ('adult', '18 سنة فأكثر', 'شاب أو رجل', Icons.person_rounded),
];

/// New account in short, focused steps — one question per screen.
/// The username is generated from the name automatically (editable), and the
/// flow ends with an optional passkey for one-tap sign-in.
class RegisterFlow extends StatefulWidget {
  const RegisterFlow({super.key});

  @override
  State<RegisterFlow> createState() => _RegisterFlowState();
}

class _RegisterFlowState extends State<RegisterFlow> {
  final _name = TextEditingController();
  final _guardianName = TextEditingController();
  final _guardianPhone = TextEditingController();
  final _mosqueSearch = TextEditingController();

  int _index = 0;
  bool _forward = true;

  String _username = '';
  bool _usernameEdited = false;
  Timer? _debounce;

  String? _ageGroup;
  List<MosqueOption>? _mosques;
  String? _mosquesError;
  MosqueOption? _mosque;

  String _pin = '';
  String _pinConfirm = '';
  int _pinShake = 0;
  String? _pinError;

  FaceCapture? _face;
  FaceCapture? _guardianFace;

  bool _submitting = false;
  String? _submitError;
  int _submitShake = 0;
  String? _fieldError;

  bool _guardianConsent = false;
  bool get _needsGuardianFace => _ageGroup == 'child';
  bool get _isMinor => _ageGroup != null && _ageGroup != 'adult';

  List<RegStep> get _steps => [
        RegStep.name,
        RegStep.age,
        RegStep.mosque,
        RegStep.pin,
        RegStep.pinConfirm,
        RegStep.face,
        if (_isMinor) RegStep.guardian,
        RegStep.review,
      ];

  RegStep get _step => _steps[_index.clamp(0, _steps.length - 1)];

  @override
  void initState() {
    super.initState();
    _loadMosques();
    _name.addListener(_onNameChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _guardianName.dispose();
    _guardianPhone.dispose();
    _mosqueSearch.dispose();
    super.dispose();
  }

  Future<void> _loadMosques() async {
    setState(() => _mosquesError = null);
    try {
      final list = await context.services.backend.fetchMosques();
      if (mounted) setState(() => _mosques = list);
    } on BackendException catch (e) {
      if (mounted) setState(() => _mosquesError = e.message);
    }
  }

  void _onNameChanged() {
    if (_usernameEdited) return;
    final name = _name.text.trim();
    setState(() {
      _fieldError = null;
      _username = name.length < 2 ? '' : UsernameSuggester.preview(name);
    });
    _debounce?.cancel();
    if (name.length < 3) return;
    _debounce = Timer(const Duration(milliseconds: 600), () async {
      try {
        final s = await context.services.backend.suggestUsername(name);
        if (mounted && !_usernameEdited && _name.text.trim() == name) setState(() => _username = s);
      } catch (_) {
        // offline: keep the local preview, the server will finalise it
      }
    });
  }

  String? _validate() {
    switch (_step) {
      case RegStep.name:
        final n = _name.text.trim();
        if (n.split(RegExp(r'\s+')).length < 2 || n.length < 5) return 'اكتب اسمك الأول واسم العائلة';
        return null;
      case RegStep.age:
        return _ageGroup == null ? 'اختر فئتك العمرية' : null;
      case RegStep.mosque:
        return _mosque == null ? 'اختر مسجدك' : null;
      case RegStep.pin:
        if (_pin.length < 4) return 'أدخل 4 أرقام';
        if (RegExp(r'^(\d)\1{3}$').hasMatch(_pin) || _pin == '1234' || _pin == '4321') return 'اختر رمزاً أصعب من هذا';
        return null;
      case RegStep.pinConfirm:
        return _pinConfirm == _pin ? null : 'الرمزان غير متطابقين';
      case RegStep.face:
        return _face == null ? 'سجّل وجهك أولاً' : null;
      case RegStep.guardian:
        if (_guardianName.text.trim().length < 3) return 'اكتب اسم ولي الأمر';
        if (!_guardianConsent) return 'يلزم تأكيد موافقة ولي الأمر';
        if (_needsGuardianFace && _guardianFace == null) return 'يلزم مسح وجه ولي الأمر';
        return null;
      case RegStep.review:
        return null;
    }
  }

  void _next() {
    final problem = _validate();
    if (problem != null) {
      HapticFeedback.heavyImpact();
      setState(() {
        _fieldError = problem;
        if (_step == RegStep.pin || _step == RegStep.pinConfirm) {
          _pinError = problem;
          _pinShake++;
          if (_step == RegStep.pin) _pin = ''; // clear so the next attempt can be typed at once
          if (_step == RegStep.pinConfirm) _pinConfirm = '';
        }
      });
      return;
    }
    FocusScope.of(context).unfocus();
    if (_step == RegStep.review) {
      _submit();
      return;
    }
    setState(() {
      _fieldError = null;
      _pinError = null;
      _forward = true;
      _index++;
    });
  }

  void _back() {
    if (_index == 0) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _fieldError = null;
      _pinError = null;
      _forward = false;
      if (_step == RegStep.pinConfirm) _pinConfirm = '';
      _index--;
    });
  }

  void _jumpTo(RegStep step) {
    final i = _steps.indexOf(step);
    if (i < 0) return;
    setState(() {
      _forward = false;
      _index = i;
      if (step == RegStep.pin) {
        _pin = '';
        _pinConfirm = '';
      }
    });
  }

  Future<void> _submit() async {
    final services = context.services;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final session = await services.backend.register(RegistrationRequest(
        name: _name.text.trim(),
        username: _username.isEmpty ? null : _username,
        pin: _pin,
        mosqueId: _mosque!.id,
        ageGroup: _ageGroup!,
        face: _face!,
        guardianName: _isMinor ? _guardianName.text.trim() : null,
        guardianPhone: _isMinor ? _guardianPhone.text.trim() : null,
        guardianFace: _needsGuardianFace ? _guardianFace : null,
      ));
      await services.checkin.saveOwnFace(_face!, userId: session.userId);
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(PageRouteBuilder(
        transitionDuration: Motion.of(context, const Duration(milliseconds: 500)),
        pageBuilder: (_, __, ___) => RegistrationSuccess(session: session),
        transitionsBuilder: (_, a, __, c) =>
            FadeTransition(opacity: CurvedAnimation(parent: a, curve: Motion.enter), child: c),
      ));
    } on BackendException catch (e) {
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      setState(() {
        _submitError = e.message;
        _submitShake++;
        if (e.message.contains('اسم المستخدم')) {
          _usernameEdited = false;
          _username = UsernameSuggester.preview(_name.text);
        }
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _editUsername() async {
    final ctrl = TextEditingController(text: _username);
    String? error;
    final result = await showFajrSheet<String>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.all(Gap.screen),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('اسم المستخدم', style: Theme.of(ctx).textTheme.headlineSmall),
              const SizedBox(height: Gap.xs),
              Text('أحرف إنجليزية صغيرة وأرقام ونقطة فقط. ستستخدمه لتسجيل الدخول.',
                  style: Theme.of(ctx).textTheme.bodyMedium),
              const SizedBox(height: Gap.lg),
              FajrTextField(
                controller: ctrl,
                label: 'اسم المستخدم',
                autofocus: true,
                icon: Icons.alternate_email_rounded,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.visiblePassword,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9._]')),
                  LengthLimitingTextInputFormatter(40)
                ],
                error: error,
              ),
              const SizedBox(height: Gap.lg),
              FajrButton(
                label: 'حفظ',
                onPressed: () {
                  final v = ctrl.text.trim().toLowerCase();
                  if (v.length < 3) {
                    setSheet(() => error = 'ثلاثة أحرف على الأقل');
                    return;
                  }
                  Navigator.of(ctx).pop(v);
                },
              ),
              const SizedBox(height: Gap.xs),
            ],
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (result != null && mounted) {
      setState(() {
        _username = result;
        _usernameEdited = true;
      });
    }
  }

  Future<void> _scanOwnFace() async {
    final c = await context.services.scanFace(context, mode: FaceScanMode.enroll, title: 'تسجيل وجهك');
    if (c != null && mounted) {
      setState(() {
        _face = c;
        _fieldError = null;
      });
    }
  }

  Future<void> _scanGuardianFace() async {
    final c = await context.services.scanFace(context, mode: FaceScanMode.enroll, title: 'وجه ولي الأمر');
    if (c != null && mounted) {
      setState(() {
        _guardianFace = c;
        _fieldError = null;
      });
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final steps = _steps;
    final isPinStep = _step == RegStep.pin || _step == RegStep.pinConfirm;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.screen - 4, Gap.xs, Gap.screen, Gap.xs),
                child: Row(
                  children: [
                    FajrBackButton(onPressed: _back),
                    const SizedBox(width: Gap.sm),
                    Expanded(
                        child: Semantics(
                      label: 'إنشاء حساب',
                      value: 'الخطوة ${_index + 1} من ${steps.length}',
                      child: _ProgressBar(value: (_index + 1) / steps.length),
                    )),
                    const SizedBox(width: Gap.sm),
                    Text('${_index + 1}/${steps.length}', style: Theme.of(context).textTheme.labelMedium),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.medium),
                  switchInCurve: Motion.enter,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, a) {
                    final incoming = child.key == ValueKey(_step);
                    // RTL: forward moves content towards the right edge's opposite (leftwards).
                    final dx = (_forward ? -1 : 1) * (incoming ? 0.12 : -0.12);
                    return FadeTransition(
                      opacity: a,
                      child:
                          SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(a), child: child),
                    );
                  },
                  child: KeyedSubtree(key: ValueKey(_step), child: _stepBody(context)),
                ),
              ),
              if (!isPinStep)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.xs, Gap.screen, Gap.md),
                  child: AuthAction.register.transition(
                    context,
                    FajrButton(
                      label: _step == RegStep.review ? 'إنشاء الحساب' : 'متابعة',
                      icon: _step == RegStep.review ? Icons.check_rounded : Icons.arrow_forward_rounded,
                      loading: _submitting,
                      onPressed: _submitting ? null : _next,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(String title, String subtitle) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: t.headlineMedium),
        const SizedBox(height: Gap.xs),
        Text(subtitle, style: t.bodyLarge?.copyWith(color: FajrPalette.of(context).secondaryLabel)),
        const SizedBox(height: Gap.xl),
      ],
    );
  }

  Widget _errorLine() {
    final p = FajrPalette.of(context);
    return AnimatedSize(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.enter,
      child: _fieldError == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: Gap.sm),
              child: Row(children: [
                Icon(Icons.error_rounded, color: p.danger, size: 18),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(_fieldError!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w700, fontSize: 14))),
              ]),
            ),
    );
  }

  Widget _stepBody(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    const pad = EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.md);

    switch (_step) {
      case RegStep.name:
        return ListView(padding: pad, children: [
          _header('ما اسمك؟', 'اكتب اسمك كما يعرفك أهل المسجد.'),
          FadeSlideIn(
            index: 2,
            child: FajrTextField(
              controller: _name,
              label: 'الاسم الكامل',
              hint: 'مثال: محمد أحمد',
              icon: Icons.badge_rounded,
              autofocus: true,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              onSubmitted: (_) => _next(),
              error: _fieldError,
            ),
          ),
          const SizedBox(height: Gap.lg),
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            child: _username.isEmpty
                ? const SizedBox.shrink()
                : FajrCard(
                    key: const ValueKey('u'),
                    padding: const EdgeInsets.all(Gap.md),
                    child: Row(children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
                        child: Icon(Icons.auto_awesome_rounded, color: p.accentText, size: 20),
                      ),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('اسم المستخدم (تلقائي)', style: t.labelMedium),
                          const SizedBox(height: 2),
                          SwapTransition(
                            child: Directionality(
                              key: ValueKey(_username),
                              textDirection: TextDirection.ltr,
                              child: Text(_username, style: t.titleMedium),
                            ),
                          ),
                        ]),
                      ),
                      FajrButton.plain(label: 'تغيير', onPressed: _editUsername),
                    ]),
                  ),
          ),
        ]);

      case RegStep.age:
        return ListView(padding: pad, children: [
          _header('كم عمرك؟', 'نستخدمه لتجربة مناسبة لعمرك. من هم دون 18 يحتاجون موافقة ولي الأمر.'),
          for (var i = 0; i < ageGroups.length; i++)
            FadeSlideIn(
              index: i + 2,
              child: Padding(
                padding: const EdgeInsets.only(bottom: Gap.sm),
                child: SelectTile(
                  title: ageGroups[i].$2,
                  subtitle: ageGroups[i].$3,
                  icon: ageGroups[i].$4,
                  selected: _ageGroup == ageGroups[i].$1,
                  onTap: () => setState(() {
                    _guardianConsent = false;
                    _guardianFace = null;
                    _ageGroup = ageGroups[i].$1;
                    _fieldError = null;
                  }),
                ),
              ),
            ),
          _errorLine(),
        ]);

      case RegStep.mosque:
        final q = _mosqueSearch.text.trim();
        final list =
            (_mosques ?? const <MosqueOption>[]).where((m) => q.isEmpty || m.name.contains(q) || m.city.contains(q)).toList();
        return ListView(padding: pad, children: [
          _header('في أي مسجد تصلّي الفجر؟', 'ستظهر نقاطك وترتيبك ضمن هذا المسجد.'),
          if ((_mosques?.length ?? 0) > 6) ...[
            FajrTextField(
                controller: _mosqueSearch,
                label: 'بحث',
                hint: 'اسم المسجد أو المدينة',
                icon: Icons.search_rounded,
                onChanged: (_) => setState(() {})),
            const SizedBox(height: Gap.md),
          ],
          if (_mosques == null && _mosquesError == null)
            const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator.adaptive())),
          if (_mosquesError != null)
            EmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'تعذّر تحميل المساجد',
                message: _mosquesError!,
                actionLabel: 'إعادة المحاولة',
                onAction: _loadMosques),
          for (var i = 0; i < list.length; i++)
            FadeSlideIn(
              index: i + 2,
              child: Padding(
                padding: const EdgeInsets.only(bottom: Gap.sm),
                child: SelectTile(
                  title: list[i].name,
                  subtitle: list[i].city,
                  icon: Icons.mosque_rounded,
                  selected: _mosque?.id == list[i].id,
                  onTap: () => setState(() {
                    _mosque = list[i];
                    _fieldError = null;
                  }),
                ),
              ),
            ),
          _errorLine(),
        ]);

      case RegStep.pin:
      case RegStep.pinConfirm:
        final confirm = _step == RegStep.pinConfirm;
        final value = confirm ? _pinConfirm : _pin;
        return Padding(
          padding: pad,
          child: Column(children: [
            _header(confirm ? 'أعد إدخال الرمز' : 'اختر رمزاً سرياً',
                confirm ? 'للتأكد من أنك تتذكره.' : '4 أرقام تستخدمها لتسجيل الدخول. لا تشاركها مع أحد.'),
            const Spacer(),
            PinPad(
              value: value,
              shakeTrigger: _pinShake,
              error: _pinError,
              onChanged: (v) {
                setState(() {
                  _pinError = null;
                  if (confirm) {
                    _pinConfirm = v;
                  } else {
                    _pin = v;
                  }
                });
                if (v.length == 4) Future.delayed(const Duration(milliseconds: 180), _next);
              },
            ),
            const Spacer(),
          ]),
        );

      case RegStep.face:
        return ListView(padding: pad, children: [
          _header('سجّل وجهك', 'وجهك هو معرّفك الفريد: يمنع إنشاء أكثر من حساب للشخص نفسه، ويؤكد حضورك في المسجد.'),
          _FaceStepCard(
            done: _face != null,
            title: _face != null ? 'تم تسجيل وجهك' : 'ستُطلب منك حركات بسيطة',
            points: const ['انظر إلى الكاميرا', 'أدر رأسك يميناً ويساراً', 'ارمش بعينيك'],
            onScan: _scanOwnFace,
          ),
          const SizedBox(height: Gap.md),
          FadeSlideIn(
            index: 4,
            child: Row(children: [
              Icon(Icons.lock_rounded, size: 16, color: p.secondaryLabel),
              const SizedBox(width: 6),
              Expanded(
                  child: Text('لا نحفظ أي صورة. نحوّل ملامحك إلى أرقام مشفّرة لا يمكن إعادة بناء الوجه منها.',
                      style: t.bodySmall)),
            ]),
          ),
          _errorLine(),
        ]);

      case RegStep.guardian:
        return ListView(padding: pad, children: [
          _header('موافقة ولي الأمر',
              _needsGuardianFace ? 'حتى سن 10 سنوات يلزم التحقق من وجه ولي الأمر.' : 'سلّم الهاتف لولي أمرك ليؤكّد موافقته.'),
          FajrTextField(
              controller: _guardianName,
              label: 'اسم ولي الأمر',
              icon: Icons.family_restroom_rounded,
              onChanged: (_) => setState(() => _fieldError = null)),
          const SizedBox(height: Gap.md),
          FajrTextField(
            controller: _guardianPhone,
            label: 'رقم هاتف ولي الأمر (اختياري)',
            icon: Icons.phone_rounded,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
          ),
          const SizedBox(height: Gap.lg),
          CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _guardianConsent,
              onChanged: (v) => setState(() {
                    _guardianConsent = v == true;
                    _fieldError = null;
                  }),
              title: const Text('أوافق بصفتي ولي الأمر على إنشاء الحساب وحفظ قالب وجه الطالب المشفّر للتحقق من الحضور.')),
          if (_needsGuardianFace)
            _FaceStepCard(
              done: _guardianFace != null,
              title: _guardianFace != null ? 'تم مسح وجه ولي الأمر' : 'سلّم الهاتف لولي أمرك',
              points: const ['يجب أن يكون ولي الأمر حاضراً', 'وجه مختلف عن وجهك'],
              onScan: _scanGuardianFace,
            ),
          _errorLine(),
        ]);

      case RegStep.review:
        return ListView(padding: pad, children: [
          _header('راجع بياناتك', 'تأكد أن كل شيء صحيح قبل إنشاء الحساب.'),
          Shake(
            trigger: _submitShake,
            child: GroupedSection(children: [
              GroupedRow(
                  icon: Icons.badge_rounded, title: _name.text.trim(), subtitle: 'الاسم', onTap: () => _jumpTo(RegStep.name)),
              GroupedRow(
                icon: Icons.alternate_email_rounded,
                title: _username,
                subtitle: 'اسم المستخدم',
                onTap: _editUsername,
              ),
              GroupedRow(
                icon: Icons.cake_rounded,
                title: ageGroups.firstWhere((a) => a.$1 == _ageGroup).$2,
                subtitle: 'الفئة العمرية',
                onTap: () => _jumpTo(RegStep.age),
              ),
              GroupedRow(
                  icon: Icons.mosque_rounded,
                  title: _mosque?.name ?? '',
                  subtitle: 'المسجد',
                  onTap: () => _jumpTo(RegStep.mosque)),
              GroupedRow(icon: Icons.pin_rounded, title: '••••', subtitle: 'الرمز السري', onTap: () => _jumpTo(RegStep.pin)),
              GroupedRow(
                icon: Icons.face_rounded,
                iconColor: p.success,
                title: 'تم تسجيل الوجه',
                subtitle: 'بصمة الوجه',
                onTap: () => _jumpTo(RegStep.face),
              ),
              if (_isMinor)
                GroupedRow(
                  icon: Icons.family_restroom_rounded,
                  title: _guardianName.text.trim(),
                  subtitle: 'ولي الأمر',
                  onTap: () => _jumpTo(RegStep.guardian),
                ),
            ]),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.enter,
            child: _submitError == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: Gap.md),
                    child: FajrCard(
                      color: p.dangerSoft,
                      padding: const EdgeInsets.all(Gap.md),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.error_rounded, color: p.danger),
                        const SizedBox(width: Gap.sm),
                        Expanded(child: Text(_submitError!, style: t.bodyMedium?.copyWith(color: p.label))),
                      ]),
                    ),
                  ),
          ),
        ]);
    }
  }
}

class _ProgressBar extends StatelessWidget {
  final double value;
  const _ProgressBar({required this.value});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Semantics(
      label: 'التقدم',
      value: '${(value * 100).round()}%',
      child: Container(
        height: 8,
        decoration: BoxDecoration(color: p.surfaceRaised, borderRadius: BorderRadius.circular(99)),
        alignment: AlignmentDirectional.centerStart,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value),
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          builder: (_, v, __) => FractionallySizedBox(
            widthFactor: v.clamp(0.0, 1.0),
            child: Container(decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(99))),
          ),
        ),
      ),
    );
  }
}

class _FaceStepCard extends StatelessWidget {
  final bool done;
  final String title;
  final List<String> points;
  final VoidCallback onScan;

  const _FaceStepCard({required this.done, required this.title, required this.points, required this.onScan});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return FadeSlideIn(
      index: 2,
      child: FajrCard(
        child: Column(children: [
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            transitionBuilder: (c, a) =>
                ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
            child: Container(
              key: ValueKey(done),
              width: 88,
              height: 88,
              decoration: BoxDecoration(color: done ? p.successSoft : p.accentSoft, shape: BoxShape.circle),
              child: Icon(done ? Icons.check_rounded : Icons.face_retouching_natural_rounded,
                  size: 44, color: done ? p.success : p.accentText),
            ),
          ),
          const SizedBox(height: Gap.md),
          Text(title, style: t.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: Gap.sm),
          if (!done)
            for (final s in points)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.check_circle_outline_rounded, size: 16, color: p.secondaryLabel),
                  const SizedBox(width: 6),
                  Text(s, style: t.bodyMedium),
                ]),
              ),
          const SizedBox(height: Gap.md),
          done
              ? FajrButton.plain(label: 'إعادة المسح', onPressed: onScan)
              : FajrButton.tinted(label: 'ابدأ المسح', icon: Icons.center_focus_strong_rounded, onPressed: onScan),
        ]),
      ),
    );
  }
}

/// Peak moment: the account exists. Celebrate, then offer a passkey for next time.
class RegistrationSuccess extends StatefulWidget {
  final UserSession session;
  const RegistrationSuccess({super.key, required this.session});

  @override
  State<RegistrationSuccess> createState() => _RegistrationSuccessState();
}

class _RegistrationSuccessState extends State<RegistrationSuccess> {
  bool _creating = false;
  bool _created = false;
  String? _error;

  Future<void> _addPasskey() async {
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      await context.services.passkeys.create(widget.session);
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _created = true);
    } on BackendException catch (e) {
      if (mounted && e.code != 'CANCELLED') setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _start() {
    context.services.session.set(widget.session);
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              ConfettiBurst(
                child: PopIn(
                  child: Center(
                    child: Container(
                      width: 120,
                      height: 120,
                      decoration: BoxDecoration(color: p.successSoft, shape: BoxShape.circle),
                      child: Icon(Icons.check_rounded, size: 64, color: p.success),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Gap.lg),
              FadeSlideIn(
                  index: 2,
                  child:
                      Text('أهلاً بك يا ${widget.session.firstName}!', textAlign: TextAlign.center, style: t.displaySmall)),
              const SizedBox(height: Gap.xs),
              FadeSlideIn(
                index: 3,
                child: Text('حسابك جاهز. على الفجر منلتقي.',
                    textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: p.secondaryLabel)),
              ),
              const SizedBox(height: Gap.lg),
              FadeSlideIn(
                index: 4,
                child: FajrCard(
                  padding: const EdgeInsets.all(Gap.md),
                  child: Row(children: [
                    Icon(Icons.alternate_email_rounded, color: p.accentText),
                    const SizedBox(width: Gap.sm),
                    Text('اسم المستخدم', style: t.bodyMedium),
                    const SizedBox(width: Gap.sm),
                    // Long usernames (or large text settings) shrink to fit instead of overflowing.
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: SelectableText(widget.session.username, style: t.titleMedium, maxLines: 1),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: Gap.md),
              FadeSlideIn(
                index: 5,
                child: FajrCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(Icons.fingerprint_rounded, color: p.accentText, size: 28),
                      const SizedBox(width: Gap.sm),
                      Expanded(child: Text('ادخل بلمسة واحدة في المرة القادمة', style: t.titleMedium)),
                    ]),
                    const SizedBox(height: Gap.xs),
                    Text('أنشئ مفتاح مرور على هذا الهاتف: تدخل ببصمتك أو قفل الشاشة دون كتابة الرمز.', style: t.bodyMedium),
                    if (_error != null) ...[
                      const SizedBox(height: Gap.xs),
                      Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w700, fontSize: 13)),
                    ],
                    const SizedBox(height: Gap.md),
                    FajrButton.tinted(
                      label: _created ? 'تمت إضافة مفتاح المرور' : 'إضافة مفتاح مرور',
                      icon: _created ? Icons.check_rounded : Icons.add_rounded,
                      loading: _creating,
                      success: _created,
                      onPressed: _created || _creating ? null : _addPasskey,
                    ),
                  ]),
                ),
              ),
              const Spacer(),
              FajrButton(label: 'ابدأ', icon: Icons.arrow_forward_rounded, onPressed: _start),
              const SizedBox(height: Gap.md),
            ],
          ),
        ),
      ),
    );
  }
}
