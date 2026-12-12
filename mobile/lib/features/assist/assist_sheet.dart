import 'package:flutter/material.dart';

import '../../app/app_scope.dart';
import '../../app/checkin_engine.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';

/// Picks the child or friend (without a phone) to check in. Their live face is then scanned
/// inside the Today circle: face only, since a PIN or a code could be known by someone who is
/// not there. Works offline from the cached mosque roster.
Future<AssistTarget?> pickFriend(BuildContext context) =>
    showFajrSheet<AssistTarget>(context, expand: true, builder: (_) => const AssistSheet());

class AssistSheet extends StatefulWidget {
  const AssistSheet({super.key});

  @override
  State<AssistSheet> createState() => _AssistSheetState();
}

class _AssistSheetState extends State<AssistSheet> {
  final _search = TextEditingController();
  List<AssistTarget> _results = const [];

  bool get _isSupervisor => context.services.session.session?.isSupervisor ?? false;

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

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, Gap.lg),
      child: _pick(p, t),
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
        Text('اختره، ثم وجّه الكاميرا إلى وجهه في الدائرة.', style: t.bodyMedium),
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
                          onTap: canPick ? () => Navigator.of(context).pop(r) : null,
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
}
