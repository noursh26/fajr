import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../app/checkin_engine.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../face/face_scan_screen.dart';

/// Record attendance for a child or friend without a phone: pick them from the
/// offline roster, then confirm with their face (or their PIN). Works offline.
class AssistSheet extends StatefulWidget {
  final VoidCallback onSaved;
  const AssistSheet({super.key, required this.onSaved});

  @override
  State<AssistSheet> createState() => _AssistSheetState();
}

class _AssistSheetState extends State<AssistSheet> {
  final _search = TextEditingController();
  List<AssistTarget> _results = const [];
  AssistTarget? _selected;
  String _pin = '';
  bool _usePin = false;
  bool _saving = false;
  bool _saved = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _query('');
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _query(String q) async {
    final s = context.services;
    final session = s.session.session;
    if (session == null) return;
    final rows = await s.checkin.searchRoster(q, excludeId: session.userId);
    if (mounted) setState(() => _results = rows);
  }

  Future<void> _save({FaceCapture? face, String? pin}) async {
    final s = context.services;
    final session = s.session.session;
    final target = _selected;
    if (session == null || target == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await s.checkin.saveAssisted(
        mosqueId: session.mosqueId,
        recorderId: session.userId,
        asSupervisor: session.isSupervisor,
        target: target,
        pin: pin,
        face: face,
      );
      HapticFeedback.heavyImpact();
      widget.onSaved();
      if (!mounted) return;
      setState(() => _saved = true);
      await Future.delayed(Motion.of(context, const Duration(milliseconds: 1200)));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذّر الحفظ على الهاتف — حاول مرة أخرى');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _withFace() async {
    final s = context.services;
    final capture = await s.scanFace(
      context,
      mode: FaceScanMode.peer,
      title: 'وجه ${_selected!.name}',
      validator: s.checkin.validatePeerFace,
    );
    if (capture != null && mounted) await _save(face: capture);
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;

    if (_saved) {
      return Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          PopIn(
            child: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(color: p.successSoft, shape: BoxShape.circle),
              child: Icon(Icons.check_rounded, size: 44, color: p.success),
            ),
          ),
          const SizedBox(height: Gap.md),
          Text('جزاك الله خيراً!', style: t.headlineSmall),
          const SizedBox(height: 4),
          Text('سُجّل حضور ${_selected!.name}', style: t.bodyMedium),
          const SizedBox(height: Gap.lg),
        ]),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.lg),
      child: AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 300)),
        switchInCurve: Motion.enter,
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(-0.05, 0), end: Offset.zero).animate(a), child: c),
        ),
        child: _selected == null ? _pick(p, t) : _confirm(p, t),
      ),
    );
  }

  Widget _pick(FajrPalette p, TextTheme t) {
    return Column(
      key: const ValueKey('pick'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('سجّل لصديق', style: t.headlineSmall),
        const SizedBox(height: 4),
        Text('لطفل أو صديق ليس معه هاتف. تُحفظ على هاتفك وتُرسل لاحقاً.', style: t.bodyMedium),
        const SizedBox(height: Gap.md),
        FajrTextField(controller: _search, label: 'ابحث بالاسم أو الرمز', icon: Icons.search_rounded, onChanged: _query),
        const SizedBox(height: Gap.md),
        Flexible(
          child: _results.isEmpty
              ? const EmptyState(
                  icon: Icons.groups_rounded,
                  title: 'لا يوجد طلاب',
                  message: 'تظهر قائمة طلاب مسجدك بعد أول مزامنة مع الإنترنت.',
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  separatorBuilder: (_, __) => const SizedBox(height: Gap.xs),
                  itemBuilder: (_, i) {
                    final r = _results[i];
                    return FadeSlideIn(
                      index: i,
                      child: FajrCard(
                        radius: Radii.tile,
                        padding: const EdgeInsets.all(Gap.sm),
                        onTap: () => setState(() {
                          _selected = r;
                          _usePin = !r.hasBiometric;
                        }),
                        child: Row(children: [
                          InitialsAvatar(name: r.name),
                          const SizedBox(width: Gap.sm),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(r.name, style: t.titleSmall),
                              if (r.shortCode != null) Text('الرمز ${r.shortCode}', style: t.bodySmall),
                            ]),
                          ),
                          Icon(Icons.chevron_right_rounded, color: p.secondaryLabel),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _confirm(FajrPalette p, TextTheme t) {
    final r = _selected!;
    return Column(
      key: const ValueKey('confirm'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          FajrIconButton(icon: Icons.arrow_back_rounded, semanticLabel: 'رجوع', onPressed: () => setState(() => _selected = null)),
          const SizedBox(width: Gap.sm),
          InitialsAvatar(name: r.name, size: 40),
          const SizedBox(width: Gap.sm),
          Expanded(child: Text(r.name, style: t.titleMedium)),
        ]),
        const SizedBox(height: Gap.lg),
        FajrSegmented<bool>(
          segments: const [(false, 'بالوجه'), (true, 'بالرمز السري')],
          value: _usePin,
          onChanged: (v) => setState(() {
            _usePin = v;
            _pin = '';
            _error = null;
          }),
        ),
        const SizedBox(height: Gap.lg),
        AnimatedSize(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          child: _usePin
              ? Column(children: [
                  Text('يُدخل ${r.name} رمزه السري', style: t.bodyMedium),
                  const SizedBox(height: Gap.md),
                  PinPad(
                    value: _pin,
                    error: _error,
                    onChanged: (v) {
                      setState(() => _pin = v);
                      if (v.length == 4) _save(pin: v);
                    },
                  ),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(r.hasBiometric ? 'وجّه الكاميرا إلى وجه ${r.name} — لا تُحفظ أي صورة.' : '${r.name} لم يسجّل وجهه بعد؛ استخدم الرمز السري.', style: t.bodyMedium),
                  const SizedBox(height: Gap.md),
                  FajrButton(label: 'مسح الوجه', icon: Icons.center_focus_strong_rounded, loading: _saving, onPressed: r.hasBiometric && !_saving ? _withFace : null),
                  if (_error != null) ...[
                    const SizedBox(height: Gap.xs),
                    Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w700, fontSize: 13)),
                  ],
                ]),
        ),
      ],
    );
  }
}
