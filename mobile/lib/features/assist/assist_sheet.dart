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
/// offline roster, then confirm with a live scan of *their* face. Face only: a PIN
/// or a code could be known by someone who is not there. Works offline.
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
  bool _saving = false;

  bool get _isSupervisor => context.services.session.session?.isSupervisor ?? false;
  bool _saved = false;
  String? _error;

  /// The phone's own decision on the last scanned face (set inside the scan validator).
  PeerVerdict? _verdict;

  /// A regular member vouches for a friend only while they themselves were checked in today:
  /// the server only counts witnesses who are present.
  bool? _selfPresent;

  @override
  void initState() {
    super.initState();
    _query('');
    _loadSelfPresence();
  }

  Future<void> _loadSelfPresence() async {
    final s = context.services;
    final session = s.session.session;
    if (session == null) return;
    final present = session.isSupervisor || await s.checkin.checkedInToday(session.userId);
    if (mounted) setState(() => _selfPresent = present);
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

  Future<void> _save(FaceCapture face, PeerVerdict verdict) async {
    final s = context.services;
    final session = s.session.session;
    final target = _selected;
    if (session == null || target == null || verdict.isBlocked) return;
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
        face: face,
      );
      HapticFeedback.heavyImpact();
      widget.onSaved();
      if (!mounted) return;
      setState(() => _saved = true);
      await Future.delayed(Motion.of(context, const Duration(milliseconds: 1600)));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذّر الحفظ على الهاتف — حاول مرة أخرى');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _withFace() async {
    final s = context.services;
    final session = s.session.session;
    final target = _selected;
    if (session == null || target == null) return;
    _verdict = null;
    setState(() => _error = null);
    final capture = await s.scanFace(
      context,
      mode: FaceScanMode.peer,
      title: 'وجه ${target.name}',
      // The face is checked on the phone, offline, before anything is saved.
      validator: (c) async {
        final v = await s.checkin.verifyPeerFace(
          target: target,
          capture: c,
          recorderId: session.userId,
          asSupervisor: session.isSupervisor,
        );
        _verdict = v;
        return v.isBlocked ? v.message : null;
      },
    );
    final verdict = _verdict;
    if (!mounted) return;
    if (capture == null || verdict == null || verdict.isBlocked) {
      if (verdict?.message != null) setState(() => _error = verdict!.message);
      return;
    }
    await _save(capture, verdict);
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;

    if (_saved) {
      final verified = _verdict?.kind == PeerVerdictKind.verified;
      return Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          PopIn(
            child: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(color: verified ? p.successSoft : p.accentSoft, shape: BoxShape.circle),
              child: Icon(
                verified ? Icons.verified_rounded : Icons.hourglass_top_rounded,
                size: 44,
                color: verified ? p.success : p.accentText,
              ),
            ),
          ),
          const SizedBox(height: Gap.md),
          Text(verified ? 'تم التحقق من وجه ${_selected!.name}' : 'حُفظ بانتظار تأكيد مشرف آخر', style: t.headlineSmall, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            verified
                ? 'سُجّل حضوره على هاتفك، وتُضاف النقاط عند المزامنة. جزاك الله خيراً!'
                : '${_selected!.name} لم يسجّل وجهه، فلا يُعتمد حضوره حتى يؤكده مشرف آخر حاضر.',
            style: t.bodyMedium,
            textAlign: TextAlign.center,
          ),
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
        if (_selfPresent == false) ...[
          const SizedBox(height: Gap.md),
          EmptyState(
            icon: Icons.how_to_reg_rounded,
            title: 'سجّل حضورك أنت أولاً',
            message: 'لا يُحتسب حضور صديقك إلا إذا كنت أنت حاضراً في المسجد.',
          ),
        ] else ...[
        const SizedBox(height: Gap.md),
        FajrTextField(controller: _search, label: 'ابحث بالاسم', icon: Icons.search_rounded, onChanged: _query),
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
                    // Without an enrolled face there is nothing to compare with, so only a
                    // supervisor (whose record waits for co-signers) can record them.
                    final canPick = r.hasBiometric || _isSupervisor;
                    return FadeSlideIn(
                      index: i,
                      child: Opacity(
                        opacity: canPick ? 1 : 0.5,
                        child: FajrCard(
                          radius: Radii.tile,
                          padding: const EdgeInsets.all(Gap.sm),
                          onTap: canPick ? () => setState(() => _selected = r) : null,
                          child: Row(children: [
                            InitialsAvatar(name: r.name),
                            const SizedBox(width: Gap.sm),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(r.name, style: t.titleSmall),
                                if (!r.hasBiometric)
                                  Text(
                                    canPick ? 'لم يسجّل وجهه — يحتاج تأكيد مشرف آخر' : 'لم يسجّل وجهه بعد',
                                    style: t.bodySmall,
                                  ),
                              ]),
                            ),
                            if (canPick) Icon(Icons.chevron_right_rounded, color: p.secondaryLabel),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
        ),
        ],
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
        Text(
          r.hasBiometric
              ? 'وجّه الكاميرا إلى وجه ${r.name}. يتحقق الهاتف من وجهه قبل الحفظ — لا تُحفظ أي صورة.'
              : 'وجّه الكاميرا إلى وجه ${r.name}. لم يسجّل وجهه بعد، فيُرسل التسجيل لتأكيد مشرف آخر.',
          style: t.bodyMedium,
        ),
        const SizedBox(height: Gap.md),
        FajrButton(label: 'مسح الوجه', icon: Icons.center_focus_strong_rounded, loading: _saving, onPressed: _saving ? null : _withFace),
        if (_error != null) ...[
          const SizedBox(height: Gap.xs),
          Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w700, fontSize: 13)),
        ],
      ],
    );
  }
}
