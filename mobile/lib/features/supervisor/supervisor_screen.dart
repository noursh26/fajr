import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';

import '../../design/tokens.dart';

/// Read-only activity for the mosque. Student check-ins go through Today.
class SupervisorScreen extends StatelessWidget {
  const SupervisorScreen({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.screen, vertical: Gap.md),
            child: Text('مراجعة الحضور', style: Theme.of(context).textTheme.displaySmall)),
        const Expanded(child: _ReviewTab()),
      ]));
}

class _ReviewTab extends StatefulWidget {
  const _ReviewTab();
  @override
  State<_ReviewTab> createState() => _ReviewTabState();
}

class _ReviewTabState extends State<_ReviewTab> {
  SupervisorFeed? _feed;
  String? _error;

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

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final f = _feed;
    if (f == null) {
      return _error != null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: 'تعذّر التحميل',
              message: _error!,
              actionLabel: 'إعادة المحاولة',
              onAction: _load)
          : const Center(child: CircularProgressIndicator.adaptive());
    }
    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        padding: const EdgeInsets.fromLTRB(Gap.screen, 0, Gap.screen, 120),
        children: [
          if (_error != null) RefreshNotice(retry: _load),
          FajrCard(
              padding: const EdgeInsets.all(Gap.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('تسجيل الطلاب', style: t.titleMedium),
                const SizedBox(height: Gap.xs),
                Text('سجّل حضورك في المسجد أولًا. من صفحة «يومي» اختر «سجّل لصديق» ثم امسح وجه الطالب أثناء وقت التسجيل.',
                    style: t.bodyMedium),
              ])),
          const SizedBox(height: Gap.lg),
          Text('سجل الشفافية', style: t.headlineSmall),
          const SizedBox(height: Gap.sm),
          if (f.events.isEmpty)
            const EmptyState(
                icon: Icons.receipt_long_rounded, title: 'السجل فارغ', message: 'تظهر هنا كل عمليات التسجيل في مسجدك.')
          else
            GroupedSection(children: [
              for (final e in f.events.take(40))
                GroupedRow(
                  icon: e.status == 'disputed' ? Icons.report_rounded : Icons.verified_rounded,
                  iconColor: e.status == 'disputed' ? p.danger : p.success,
                  title: e.actorName.isEmpty ? e.studentName : '${e.actorName} ← ${e.studentName}',
                  subtitle: e.createdAt,
                  showChevron: false,
                  trailing: e.status == 'disputed' ? StatusPill(label: 'معترض عليه', color: p.danger) : null,
                ),
            ]),
        ],
      ),
    );
  }
}
