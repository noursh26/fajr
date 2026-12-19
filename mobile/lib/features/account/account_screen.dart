import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../core/passkey/passkey_service.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/scene.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../face/face_scan_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  UserSession? _session;
  bool _leaving = false;
  StoredPasskey? _passkey;
  bool _passkeyBusy = false;

  @override
  void initState() {
    super.initState();
    _loadPasskey();
  }

  Future<void> _loadPasskey() async {
    final s = await context.services.passkeys.vault.stored();
    if (mounted) setState(() => _passkey = s);
  }

  Future<void> _togglePasskey() async {
    final services = context.services;
    final session = services.session.session ?? _session;
    if (session == null) return;
    setState(() => _passkeyBusy = true);
    try {
      if (_passkey == null) {
        await services.passkeys.create(session);
        if (mounted) showFajrToast(context, 'تمت إضافة مفتاح المرور لهذا الهاتف', icon: Icons.fingerprint_rounded);
      } else {
        final ok =
            await _confirm('إزالة مفتاح المرور؟', 'ستحتاج اسم المستخدم والرمز السري لتسجيل الدخول على هذا الهاتف.', 'إزالة');
        if (ok != true) return;
        final remote = await services.backend.listPasskeys();
        for (final k in remote) {
          if (k.label == 'هذا الهاتف') await services.backend.deletePasskey(k.id);
        }
        await services.passkeys.vault.clear();
      }
      await _loadPasskey();
    } on BackendException catch (e) {
      if (mounted && e.code != 'CANCELLED') showFajrToast(context, e.message, error: true, icon: Icons.error_rounded);
    } finally {
      if (mounted) setState(() => _passkeyBusy = false);
    }
  }

  Future<void> _reEnrollFace() async {
    final services = context.services;
    final owner = services.session.session;
    if (owner == null) return;
    final capture = await services.scanFace(context, mode: FaceScanMode.enroll, title: 'تحديث بصمة الوجه');
    if (capture == null || !mounted) return;
    try {
      String input = '';
      final pin = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: const Text('أكّد رمزك السري'),
                  content: TextField(
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      obscureText: true,
                      onChanged: (v) => input = v,
                      onSubmitted: (v) => Navigator.pop(ctx, v)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, input), child: const Text('تحديث الوجه'))
                  ]));
      if (pin == null || pin.isEmpty || owner.token != services.session.session?.token) return;
      await services.backend.enrollFace(capture, pin: pin);
      if (owner.token != services.session.session?.token) return;
      await services.checkin.saveOwnFace(capture, userId: owner.userId);
      if (mounted) showFajrToast(context, 'تم تحديث بصمة الوجه', icon: Icons.face_rounded);
    } on BackendException catch (e) {
      if (mounted) showFajrToast(context, e.message, error: true, icon: Icons.error_rounded);
    }
  }

  Future<void> _requestExcuse() async {
    final sent = await showFajrSheet<bool>(context, builder: (_) => const _ExcuseSheet());
    if (sent == true && mounted) showFajrToast(context, 'أُرسل طلب العذر للمشرف — سلسلتك محفوظة حتى البت فيه');
  }

  Future<bool?> _confirm(String title, String message, String action, {bool destructive = true}) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action,
                style: TextStyle(color: destructive ? FajrPalette.of(ctx).danger : null, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> _logout() async {
    final services = context.services;
    final ok = await _confirm('تسجيل الخروج؟', 'تبقى تسجيلاتك غير المتزامنة محفوظة على الهاتف.', 'تسجيل الخروج');
    if (ok != true || !mounted || _leaving) return;
    setState(() => _leaving = true);
    try {
      await services.backend.logout();
      services.session.set(null);
    } catch (_) {
      if (mounted) showFajrToast(context, 'تعذّر إنهاء الجلسة. أعد المحاولة.', error: true);
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _delete() async {
    final services = context.services;
    final ok =
        await _confirm('حذف الحساب نهائياً؟', 'تُحذف بياناتك وبصمة وجهك المشفّرة ونقاطك ولا يمكن التراجع.', 'حذف نهائي');
    if (ok != true || !mounted || _leaving) return;
    setState(() => _leaving = true);
    try {
      await services.backend.deleteAccount();
      await services.passkeys.vault.clear();
      HapticFeedback.heavyImpact();
      services.session.set(null);
    } on BackendException catch (e) {
      if (mounted) showFajrToast(context, e.message, error: true, icon: Icons.error_rounded);
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final live = context.services.session.session;
    if (live != null) _session = live;
    final s = live ?? _session;
    if (s == null) return const SizedBox.shrink();
    if (_leaving) return const Center(child: CircularProgressIndicator.adaptive(semanticsLabel: 'إنهاء الجلسة'));
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(Gap.screen, MediaQuery.paddingOf(context).top + Gap.md, Gap.screen, 120),
      children: [
        Text('حسابي', style: t.displaySmall),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          child: FajrCard(
            child: Row(children: [
              InitialsAvatar(name: s.name, size: 64),
              const SizedBox(width: Gap.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.name, style: t.headlineSmall),
                  Directionality(textDirection: TextDirection.ltr, child: Text('@${s.username}', style: t.bodyMedium)),
                  const SizedBox(height: 4),
                  StatusPill(label: s.mosqueName, color: p.accentText, icon: Icons.mosque_rounded),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 1,
          child: GroupedSection(header: 'الأمان', children: [
            GroupedRow(
              icon: Icons.fingerprint_rounded,
              title: 'مفتاح المرور',
              subtitle: _passkey == null ? 'ادخل ببصمتك بدل الرمز' : 'مفعّل على هذا الهاتف',
              trailing: _passkeyBusy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator.adaptive(strokeWidth: 2))
                  : StatusPill(
                      label: _passkey == null ? 'إضافة' : 'مفعّل', color: _passkey == null ? p.accentText : p.success),
              onTap: _passkeyBusy ? null : _togglePasskey,
            ),
            GroupedRow(
                icon: Icons.face_rounded, title: 'بصمة الوجه', subtitle: 'أعد التسجيل إذا تغيّر مظهرك', onTap: _reEnrollFace),
          ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 2,
          child:
              GroupedSection(header: 'الحضور', footer: 'السفر أو المرض لا يكسر سلسلتك إذا وافق المشرف على العذر.', children: [
            GroupedRow(
                icon: Icons.beach_access_rounded,
                iconColor: p.info,
                title: 'طلب عذر ليوم',
                subtitle: 'سفر، مرض، ظرف عائلي',
                onTap: _requestExcuse),
          ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 3,
          child: GroupedSection(header: 'الخصوصية', children: [
            GroupedRow(
              icon: Icons.shield_moon_rounded,
              iconColor: p.success,
              title: 'لا نحفظ صوراً لوجهك',
              subtitle: 'نحفظ أرقاماً مشفّرة فقط، ويمكنك حذفها مع حسابك متى شئت.',
              showChevron: false,
            ),
          ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 4,
          child: GroupedSection(children: [
            GroupedRow(
              icon: Icons.photo_library_rounded,
              title: 'صور المساجد',
              subtitle: 'الجامع الأموي ومساجد من سوريا، ومن صوّرها',
              onTap: () => showFajrSheet<void>(context, builder: (_) => const _PhotoCredits()),
            ),
          ]),
        ),
        const SizedBox(height: Gap.lg),
        FadeSlideIn(
          index: 5,
          child: GroupedSection(children: [
            GroupedRow(icon: Icons.logout_rounded, title: 'تسجيل الخروج', onTap: _logout, showChevron: false),
            GroupedRow(
                icon: Icons.delete_forever_rounded,
                title: 'حذف الحساب',
                destructive: true,
                onTap: _delete,
                showChevron: false),
          ]),
        ),
      ],
    );
  }
}

/// Who took the mosque photos used in the app, as their licences require.
class _PhotoCredits extends StatelessWidget {
  const _PhotoCredits();

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.xl),
      children: [
        Text('صور المساجد', style: t.titleLarge),
        const SizedBox(height: Gap.xs),
        Text('صور من ويكيميديا كومنز، مستخدمة وفق رخص المشاع الإبداعي المذكورة.',
            style: t.bodyMedium?.copyWith(color: p.secondaryLabel)),
        const SizedBox(height: Gap.md),
        for (final c in BrandArt.credits)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.mosque_rounded, size: 20, color: p.accentText),
              ),
              const SizedBox(width: Gap.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.place, style: t.titleSmall),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text('${c.author} · ${c.license}', style: t.bodySmall?.copyWith(color: p.secondaryLabel)),
                  ),
                ]),
              ),
            ]),
          ),
      ],
    );
  }
}

class _ExcuseSheet extends StatefulWidget {
  const _ExcuseSheet();
  @override
  State<_ExcuseSheet> createState() => _ExcuseSheetState();
}

class _ExcuseSheetState extends State<_ExcuseSheet> {
  static const _reasons = [
    ('travel', 'سفر', Icons.flight_rounded),
    ('sick', 'مرض', Icons.sick_rounded),
    ('family', 'ظرف عائلي', Icons.family_restroom_rounded)
  ];
  String _kind = 'travel';
  final _note = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final label = _reasons.firstWhere((r) => r.$1 == _kind).$2;
    try {
      await context.services.backend.requestStreakFreeze(_note.text.trim().isEmpty ? label : '$label: ${_note.text.trim()}');
      if (mounted) Navigator.of(context).pop(true);
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Gap.screen),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('طلب عذر لليوم', style: t.headlineSmall),
        const SizedBox(height: Gap.xs),
        Text('يراجعه مشرف مسجدك. عند الموافقة لا تنقطع سلسلتك.', style: t.bodyMedium),
        const SizedBox(height: Gap.lg),
        for (final r in _reasons)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.xs),
            child: SelectTile(title: r.$2, icon: r.$3, selected: _kind == r.$1, onTap: () => setState(() => _kind = r.$1)),
          ),
        const SizedBox(height: Gap.sm),
        FajrTextField(controller: _note, label: 'ملاحظة (اختياري)', error: _error),
        const SizedBox(height: Gap.lg),
        FajrButton(label: 'إرسال الطلب', icon: Icons.send_rounded, loading: _busy, onPressed: _busy ? null : _send),
      ]),
    );
  }
}
