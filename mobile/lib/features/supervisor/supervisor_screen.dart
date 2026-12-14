import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';

/// Supervisor tools: confirm pending check-ins, and award/deduct points quickly
/// for one or many students (encouragement, helping, behaviour, competitions).
class SupervisorScreen extends StatefulWidget {
  const SupervisorScreen({super.key});

  @override
  State<SupervisorScreen> createState() => _SupervisorScreenState();
}

class _SupervisorScreenState extends State<SupervisorScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الإشراف', style: t.displaySmall),
            const SizedBox(height: Gap.md),
            FajrSegmented<int>(segments: const [(0, 'نقاط الطلاب'), (1, 'مراجعة الحضور')], value: _tab, onChanged: (v) => setState(() => _tab = v)),
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 280)),
            switchInCurve: Motion.enter,
            child: _tab == 0 ? const _PointsTab(key: ValueKey('pts')) : const _ReviewTab(key: ValueKey('rev')),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- points

class _PointsTab extends StatefulWidget {
  const _PointsTab({super.key});
  @override
  State<_PointsTab> createState() => _PointsTabState();
}

class _PointsTabState extends State<_PointsTab> {
  PointsRoster? _roster;
  String? _error;
  final Set<int> _selected = {};
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await context.services.backend.fetchPointsRoster();
      if (mounted) {
        setState(() {
          _roster = r;
          _selected.retainAll(r.students.map((s) => s.id));
          _error = null;
        });
      }
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _openAward() async {
    final r = _roster!;
    final result = await showFajrSheet<List<(int, int)>>(
      context,
      builder: (_) => AwardSheet(roster: r, studentIds: _selected.toList()),
    );
    if (result == null || !mounted) return;
    final totals = {for (final x in result) x.$1: x.$2};
    setState(() {
      _roster = PointsRoster(
        maxPerAction: r.maxPerAction,
        categories: r.categories,
        students: [for (final s in r.students) totals.containsKey(s.id) ? s.withPoints(totals[s.id]!) : s],
      );
      _selected.clear();
    });
    showFajrToast(context, 'تم تحديث نقاط ${result.length} طالب');
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final r = _roster;
    if (r == null) {
      return _error != null
          ? EmptyState(icon: Icons.wifi_off_rounded, title: 'تعذّر التحميل', message: _error!, actionLabel: 'إعادة المحاولة', onAction: _load)
          : const Center(child: CircularProgressIndicator.adaptive());
    }
    final q = _search.text.trim();
    final list = r.students.where((s) => q.isEmpty || s.name.contains(q) || (s.shortCode ?? '').contains(q)).toList();
    final allSelected = list.isNotEmpty && list.every((s) => _selected.contains(s.id));

    return Stack(children: [
      RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(Gap.screen, 0, Gap.screen, 200),
          children: [
            if (_error != null) RefreshNotice(retry: _load),
            FajrTextField(controller: _search, label: 'ابحث عن طالب', icon: Icons.search_rounded, onChanged: (_) => setState(() {})),
            const SizedBox(height: Gap.sm),
            Row(children: [
              Expanded(child: Text('${list.length} طالب', style: t.labelMedium)),
              FajrButton.plain(
                label: allSelected ? 'إلغاء التحديد' : 'تحديد الكل',
                onPressed: list.isEmpty ? null : () => setState(() {
                  if (allSelected) {
                    _selected.removeAll(list.map((s) => s.id));
                  } else {
                    _selected.addAll(list.map((s) => s.id));
                  }
                }),
              ),
            ]),
            const SizedBox(height: Gap.xs),
            if (list.isEmpty)
              EmptyState(icon: Icons.search_off_rounded,
                title: q.isEmpty ? 'لا يوجد طلاب بعد' : 'لا توجد نتائج',
                message: q.isEmpty ? 'تظهر هنا قائمة طلاب مسجدك.' : 'جرّب اسمًا آخر أو رمز الطالب.'),
            for (var i = 0; i < list.length; i++)
              FadeSlideIn(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Gap.xs),
                  child: _StudentRow(
                    s: list[i],
                    selected: _selected.contains(list[i].id),
                    onTap: () => setState(() {
                      if (!_selected.remove(list[i].id)) _selected.add(list[i].id);
                    }),
                  ),
                ),
              ),
          ],
        ),
      ),
      // Action bar rises when something is selected.
      Positioned(
        left: Gap.screen,
        right: Gap.screen,
        bottom: 100,
        child: IgnorePointer(ignoring: _selected.isEmpty, child: AnimatedSlide(
          offset: _selected.isEmpty ? const Offset(0, 1.6) : Offset.zero,
          duration: Motion.of(context, const Duration(milliseconds: 340)),
          curve: _selected.isEmpty ? Curves.easeIn : Motion.enter,
          child: AnimatedOpacity(
            opacity: _selected.isEmpty ? 0 : 1,
            duration: Motion.of(context, Motion.fast),
            child: Container(
              padding: const EdgeInsets.all(Gap.xs),
              decoration: ShapeDecoration(
                color: p.label,
                shape: continuous(30),
                shadows: [BoxShadow(color: p.shadow, blurRadius: 24, offset: const Offset(0, 8))],
              ),
              child: Row(children: [
                const SizedBox(width: Gap.sm),
                Expanded(child: Text('${_selected.length} محدد', style: t.titleSmall?.copyWith(color: p.background))),
                FajrButton(label: 'منح / خصم نقاط', icon: Icons.add_circle_rounded, compact: true, expand: false, onPressed: _selected.isEmpty ? null : _openAward),
              ]),
            ),
          ),
        )),
      ),
    ]);
  }
}

class _StudentRow extends StatelessWidget {
  final RosterStudent s;
  final bool selected;
  final VoidCallback onTap;
  const _StudentRow({required this.s, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Semantics(
      selected: selected,
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.98,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
          decoration: ShapeDecoration(
            color: selected ? p.accentSoft : p.surface,
            shape: continuous(Radii.tile, side: BorderSide(color: selected ? p.accent : Colors.transparent, width: 1.5)),
          ),
          child: Row(children: [
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: selected
                  ? Icon(Icons.check_circle_rounded, key: const ValueKey(1), color: p.accentText, size: 40)
                  : InitialsAvatar(key: const ValueKey(0), name: s.name, size: 40),
            ),
            const SizedBox(width: Gap.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name, style: t.titleSmall),
                Text([if (s.shortCode != null) 'الرمز ${s.shortCode}', 'سلسلة ${s.currentStreak}'].join(' · '), style: t.bodySmall),
              ]),
            ),
            AnimatedNumber(value: s.totalPoints, style: t.titleMedium),
          ]),
        ),
      ),
    );
  }
}

/// Award or deduct points for the selected students.
class AwardSheet extends StatefulWidget {
  final PointsRoster roster;
  final List<int> studentIds;
  const AwardSheet({super.key, required this.roster, required this.studentIds});

  @override
  State<AwardSheet> createState() => _AwardSheetState();
}

class _AwardSheetState extends State<AwardSheet> {
  int _points = 5;
  bool _deduct = false;
  late String _category = widget.roster.categories.isNotEmpty ? widget.roster.categories.first.$1 : 'encouragement';
  final _reason = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reason.text.trim().length < 3) {
      setState(() => _error = 'اكتب سبباً مختصراً — يظهر للطالب في سجل نقاطه');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final totals = await context.services.backend.adjustPoints(
        studentIds: widget.studentIds,
        points: _deduct ? -_points : _points,
        category: _category,
        reason: _reason.text.trim(),
      );
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).pop(totals);
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final max = widget.roster.maxPerAction;
    final color = _deduct ? p.danger : p.success;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.studentIds.length == 1 ? 'نقاط لطالب واحد' : 'نقاط لـ ${widget.studentIds.length} طلاب', style: t.headlineSmall),
        const SizedBox(height: Gap.md),
        FajrSegmented<bool>(segments: const [(false, 'منح'), (true, 'خصم')], value: _deduct, onChanged: (v) => setState(() => _deduct = v)),
        const SizedBox(height: Gap.lg),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          FajrIconButton(icon: Icons.remove_rounded, semanticLabel: 'أقل', onPressed: _points > 1 ? () => setState(() => _points--) : null),
          SizedBox(
            width: 140,
            child: Center(
              child: AnimatedNumber(
                value: _points,
                prefix: _deduct ? '−' : '+',
                duration: const Duration(milliseconds: 260),
                style: t.displaySmall?.copyWith(fontSize: 48, color: color),
              ),
            ),
          ),
          FajrIconButton(icon: Icons.add_rounded, semanticLabel: 'أكثر', onPressed: _points < max ? () => setState(() => _points++) : null),
        ]),
        const SizedBox(height: Gap.sm),
        Wrap(alignment: WrapAlignment.center, spacing: Gap.xs, runSpacing: Gap.xs, children: [
          for (final v in [1, 2, 5, 10, 20, 50].where((v) => v <= max))
            _Chip(label: '$v', selected: _points == v, onTap: () => setState(() => _points = v)),
        ]),
        const SizedBox(height: Gap.lg),
        Text('السبب', style: t.titleSmall),
        const SizedBox(height: Gap.xs),
        Wrap(spacing: Gap.xs, runSpacing: Gap.xs, children: [
          for (final c in widget.roster.categories) _Chip(label: c.$2, selected: _category == c.$1, onTap: () => setState(() => _category = c.$1)),
        ]),
        const SizedBox(height: Gap.md),
        FajrTextField(controller: _reason, label: 'تفاصيل يراها الطالب', hint: 'مثال: ساعد في ترتيب المصلى', error: _error, onChanged: (_) => setState(() => _error = null)),
        const SizedBox(height: Gap.lg),
        FajrButton(
          label: _deduct ? 'خصم $_points نقطة' : 'منح $_points نقطة',
          icon: _deduct ? Icons.remove_circle_rounded : Icons.card_giftcard_rounded,
          style: _deduct ? FajrButtonStyle.destructive : FajrButtonStyle.filled,
          loading: _busy,
          onPressed: _busy ? null : _submit,
        ),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Semantics(
      selected: selected,
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          constraints: const BoxConstraints(minHeight: 44, minWidth: 52),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: ShapeDecoration(color: selected ? p.accent : p.surfaceRaised, shape: const StadiumBorder()),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'NotoSansArabic', fontFamilyFallback: const ['Roboto'], fontWeight: FontWeight.w700, fontSize: 15, color: selected ? p.onAccent : p.label)),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- review

class _ReviewTab extends StatefulWidget {
  const _ReviewTab({super.key});
  @override
  State<_ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<_ReviewTab> {
  SupervisorFeed? _feed;
  String? _error;
  final Set<int> _signed = {};
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final f = await context.services.backend.fetchSupervisorFeed();
      if (mounted) {
        setState(() {
          _feed = f;
          _error = null;
        });
      }
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _coSign(TransparencyItem i) async {
    setState(() => _busy.add(i.id));
    try {
      await context.services.backend.coSign(i.checkinId ?? i.id);
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _signed.add(i.id));
    } on BackendException catch (e) {
      if (mounted) showFajrToast(context, e.message, error: true, icon: Icons.error_rounded);
    } finally {
      if (mounted) setState(() => _busy.remove(i.id));
    }
  }

  Future<void> _dispute(TransparencyItem i) async {
    final ctrl = TextEditingController();
    final reason = await showFajrSheet<String>(
      context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(Gap.screen),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('اعتراض على تسجيل ${i.studentName}', style: Theme.of(ctx).textTheme.headlineSmall),
          const SizedBox(height: Gap.xs),
          Text('يُلغى الحضور وتُحذف نقاطه، ويُسجّل اعتراضك في سجل الشفافية.', style: Theme.of(ctx).textTheme.bodyMedium),
          const SizedBox(height: Gap.md),
          FajrTextField(controller: ctrl, label: 'السبب', autofocus: true),
          const SizedBox(height: Gap.lg),
          FajrButton(label: 'تأكيد الاعتراض', style: FajrButtonStyle.destructive, onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim())),
          const SizedBox(height: Gap.xs),
          Center(child: FajrButton.plain(label: 'إلغاء', onPressed: () => Navigator.of(ctx).pop())),
        ]),
      ),
    );
    ctrl.dispose();
    if (reason == null || reason.length < 3 || !mounted) return;
    try {
      await context.services.backend.dispute(i.id, reason);
      if (mounted) showFajrToast(context, 'تم تسجيل الاعتراض');
      _load();
    } on BackendException catch (e) {
      if (mounted) showFajrToast(context, e.message, error: true, icon: Icons.error_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final f = _feed;
    if (f == null) {
      return _error != null
          ? EmptyState(icon: Icons.wifi_off_rounded, title: 'تعذّر التحميل', message: _error!, actionLabel: 'إعادة المحاولة', onAction: _load)
          : const Center(child: CircularProgressIndicator.adaptive());
    }
    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.fromLTRB(Gap.screen, 0, Gap.screen, 120),
        children: [
          if (_error != null) RefreshNotice(retry: _load),
          Text('بانتظار التأكيد', style: t.headlineSmall),
          const SizedBox(height: Gap.sm),
          if (f.awaitingQuorum.isEmpty)
            const EmptyState(icon: Icons.task_alt_rounded, title: 'لا شيء بانتظارك', message: 'كل تسجيلات اليوم مؤكدة.')
          else
            for (var i = 0; i < f.awaitingQuorum.length; i++)
              FadeSlideIn(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Gap.xs),
                  child: FajrCard(
                    radius: Radii.tile,
                    padding: const EdgeInsets.all(Gap.md),
                    child: Row(children: [
                      InitialsAvatar(name: f.awaitingQuorum[i].studentName, size: 40),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(f.awaitingQuorum[i].studentName, style: t.titleSmall),
                          Text(f.awaitingQuorum[i].createdAt, style: t.bodySmall),
                        ]),
                      ),
                      FajrButton.tinted(
                        label: _signed.contains(f.awaitingQuorum[i].id) ? 'تم' : 'تأكيد',
                        compact: true,
                        expand: false,
                        loading: _busy.contains(f.awaitingQuorum[i].id),
                        success: _signed.contains(f.awaitingQuorum[i].id),
                        onPressed: _signed.contains(f.awaitingQuorum[i].id) ? null : () => _coSign(f.awaitingQuorum[i]),
                      ),
                    ]),
                  ),
                ),
              ),
          const SizedBox(height: Gap.lg),
          Text('سجل الشفافية', style: t.headlineSmall),
          const SizedBox(height: Gap.sm),
          if (f.events.isEmpty)
            const EmptyState(icon: Icons.receipt_long_rounded, title: 'السجل فارغ', message: 'تظهر هنا كل عمليات التسجيل في مسجدك.')
          else
            GroupedSection(children: [
              for (final e in f.events.take(40))
                GroupedRow(
                  icon: e.status == 'disputed' ? Icons.report_rounded : Icons.verified_rounded,
                  iconColor: e.status == 'disputed' ? p.danger : p.success,
                  title: e.actorName.isEmpty ? e.studentName : '${e.actorName} ← ${e.studentName}',
                  subtitle: e.createdAt,
                  showChevron: false,
                  trailing: e.status == 'disputed' ? StatusPill(label: 'معترض عليه', color: p.danger) : FajrButton.plain(label: 'اعتراض', onPressed: () => _dispute(e)),
                ),
            ]),
        ],
      ),
    );
  }
}
