import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../app/checkin_engine.dart';
import '../../core/api/models.dart';
import '../../core/time/offline_clock_service.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../assist/assist_sheet.dart';
import '../face/face_scan_screen.dart';
import 'tiers.dart';

enum CheckinStage { idle, scanning, bluetoothOff, qrFallback, face, saving, saved }

/// "Today": the Fajr window, the one-tap check-in, and the streak.
class TodayScreen extends StatefulWidget {
  /// Clock override for tests/goldens.
  final DateTime Function()? now;
  const TodayScreen({super.key, this.now});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  CheckinStage _stage = CheckinStage.idle;
  bool _doneToday = false;
  int _pending = 0;
  PointsSummary? _points;
  List<FajrDayWindow> _schedule = const [];
  Timer? _ticker;
  String? _faceError;
  bool _celebrate = false;

  DateTime get _now => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final s = context.services;
    final session = s.session.session!;
    s.checkin.startAutoSync((count) {
      _refreshPending();
      if (mounted && count > 0) showFajrToast(context, 'تمت مزامنة $count تسجيل تلقائياً', icon: Icons.cloud_done_rounded);
    });
    final results = await Future.wait<Object?>([
      s.checkin.checkedInToday(session.userId),
      s.checkin.pendingCount(),
      s.backend.cachedSchedule(),
    ]);
    if (!mounted) return;
    setState(() {
      _doneToday = results[0] as bool;
      _pending = results[1] as int;
      _schedule = results[2] as List<FajrDayWindow>;
      if (_doneToday) _stage = CheckinStage.saved;
    });
    try {
      final pts = await s.backend.fetchMyPoints();
      if (mounted) {
        setState(() {
          _points = pts;
          if (pts.attendedToday) _doneToday = true;
        });
      }
    } catch (_) {
      // offline: the session's cached streak is shown
    }
  }

  Future<void> _refreshPending() async {
    final c = await context.services.checkin.pendingCount();
    if (mounted) setState(() => _pending = c);
  }

  Future<void> _startCheckin() async {
    final s = context.services;
    final session = s.session.session!;
    HapticFeedback.mediumImpact();
    setState(() {
      _stage = CheckinStage.scanning;
      _faceError = null;
    });
    final outcome = await s.checkin.probe(mosqueId: session.mosqueId, userId: session.userId);
    if (!mounted) return;
    setState(() {
      _stage = switch (outcome) {
        ProbeOutcome.bluetoothOff => CheckinStage.bluetoothOff,
        ProbeOutcome.nearby => CheckinStage.face,
        ProbeOutcome.nobody => CheckinStage.qrFallback,
      };
    });
    if (outcome == ProbeOutcome.nearby) HapticFeedback.lightImpact();
  }

  Future<void> _scanPeerQr() async {
    final s = context.services;
    final sighting = await s.openPeerQr(context, s.session.session!);
    if (sighting == null || !mounted) return;
    s.checkin.addPeerSighting(sighting);
    HapticFeedback.lightImpact();
    setState(() => _stage = CheckinStage.face);
  }

  Future<void> _confirmFace() async {
    final s = context.services;
    final session = s.session.session!;
    final capture = await s.scanFace(
      context,
      mode: FaceScanMode.verify,
      title: 'تأكيد الحضور',
      validator: s.checkin.validateOwnFace,
    );
    if (capture == null || !mounted) return;
    setState(() => _stage = CheckinStage.saving);
    try {
      await s.checkin.saveSelfCheckin(mosqueId: session.mosqueId, userId: session.userId, liveness: capture.livenessScore);
      HapticFeedback.heavyImpact();
      Future.delayed(const Duration(milliseconds: 110), HapticFeedback.mediumImpact);
      await _refreshPending();
      if (mounted) {
        setState(() {
          _doneToday = true;
          _celebrate = true;
          _stage = CheckinStage.saved;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _stage = CheckinStage.face;
          _faceError = 'تعذّر حفظ التسجيل على الهاتف — حاول مرة أخرى';
        });
      }
    }
  }

  void _openAssist() {
    showFajrSheet<void>(context, expand: true, builder: (_) => AssistSheet(onSaved: _refreshPending));
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final session = context.services.session.session!;
    final streak = _points?.currentStreak ?? session.currentStreak;
    final effectiveStreak = _doneToday && !(_points?.attendedToday ?? false) ? streak + 1 : streak;

    return RefreshIndicator.adaptive(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, 120),
              sliver: SliverList.list(children: [
                FadeSlideIn(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_greeting(), style: t.bodyMedium),
                        Text(session.firstName, style: t.displaySmall),
                      ]),
                    ),
                    if (_pending > 0)
                      PopIn(child: StatusPill(label: '$_pending بانتظار المزامنة', color: p.warning, icon: Icons.cloud_upload_rounded))
                    else
                      StatusPill(label: session.mosqueName, color: p.accentText, icon: Icons.mosque_rounded),
                  ]),
                ),
                const SizedBox(height: Gap.lg),
                FadeSlideIn(index: 1, child: _FajrWindowCard(schedule: _schedule, now: _now)),
                const SizedBox(height: Gap.md),
                FadeSlideIn(
                  index: 2,
                  child: AnimatedSize(
                    duration: Motion.of(context, Motion.medium),
                    curve: Motion.enter,
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, const Duration(milliseconds: 320)),
                      switchInCurve: Motion.enter,
                      transitionBuilder: (c, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: c),
                      ),
                      child: KeyedSubtree(key: ValueKey(_stage), child: _checkinCard(p, t)),
                    ),
                  ),
                ),
                const SizedBox(height: Gap.md),
                FadeSlideIn(index: 3, child: _StreakCard(streak: effectiveStreak, hint: _points?.hint)),
                const SizedBox(height: Gap.md),
                FadeSlideIn(
                  index: 4,
                  child: Row(children: [
                    Expanded(
                      child: _QuickAction(
                        icon: Icons.volunteer_activism_rounded,
                        title: 'سجّل لصديق',
                        subtitle: 'طفل أو صديق بلا هاتف',
                        onTap: _openAssist,
                      ),
                    ),
                    const SizedBox(width: Gap.sm),
                    Expanded(
                      child: _QuickAction(
                        icon: Icons.qr_code_2_rounded,
                        title: 'رمز QR',
                        subtitle: 'امسح أو اعرض رمزك',
                        onTap: _scanPeerQr,
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  String _greeting() {
    final h = _now.hour;
    if (h < 12) return 'صباح الخير،';
    if (h < 18) return 'مساء الخير،';
    return 'مساء النور،';
  }

  Widget _checkinCard(FajrPalette p, TextTheme t) {
    switch (_stage) {
      case CheckinStage.idle:
        return FajrCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
                child: Icon(Icons.how_to_reg_rounded, color: p.accentText),
              ),
              const SizedBox(width: Gap.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('هل أنت في المسجد؟', style: t.titleMedium),
                  Text('سجّل حضورك في ثوانٍ — يعمل بدون إنترنت.', style: t.bodySmall),
                ]),
              ),
            ]),
            const SizedBox(height: Gap.md),
            FajrButton(label: 'سجّل حضور الفجر', icon: Icons.touch_app_rounded, onPressed: _startCheckin),
          ]),
        );
      case CheckinStage.scanning:
        return FajrCard(
          child: Column(children: [
            const _Radar(),
            const SizedBox(height: Gap.md),
            Text('نتأكد من وجودك في المسجد…', style: t.titleMedium),
            const SizedBox(height: 2),
            Text('نبحث عن هواتف المصلين حولك عبر البلوتوث', style: t.bodySmall, textAlign: TextAlign.center),
          ]),
        );
      case CheckinStage.bluetoothOff:
        return _StageCard(
          icon: Icons.bluetooth_disabled_rounded,
          color: p.warning,
          title: 'شغّل البلوتوث',
          message: 'نستخدم البلوتوث للتحقق من وجودك في المسجد. فعّل البلوتوث واسمح بإذن الأجهزة القريبة ثم حاول مجدداً.',
          action: 'حاول مجدداً',
          onAction: _startCheckin,
          secondary: 'أكمل بمسح رمز QR',
          onSecondary: () => setState(() => _stage = CheckinStage.qrFallback),
        );
      case CheckinStage.qrFallback:
        return _StageCard(
          icon: Icons.qr_code_scanner_rounded,
          color: p.info,
          title: 'لم نجد أحداً حولك',
          message: 'امسح رمز QR من هاتف صديق أو المشرف بجانبك لإثبات وجودك.',
          action: 'مسح رمز QR',
          onAction: _scanPeerQr,
          secondary: 'ابحث مرة أخرى',
          onSecondary: _startCheckin,
        );
      case CheckinStage.face:
        return _StageCard(
          icon: Icons.face_retouching_natural_rounded,
          color: p.success,
          title: 'وجدنا المسجد — خطوة أخيرة',
          message: _faceError ?? 'أكّد أنك أنت بمسح سريع للوجه (بدون حفظ أي صورة).',
          action: 'تأكيد بالوجه',
          onAction: _confirmFace,
        );
      case CheckinStage.saving:
        return const FajrCard(child: Center(child: Padding(padding: EdgeInsets.all(Gap.lg), child: CircularProgressIndicator.adaptive())));
      case CheckinStage.saved:
        return ConfettiBurst(
          play: _celebrate,
          child: FajrCard(
            color: p.successSoft,
            child: Column(children: [
              PopIn(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(color: p.success, shape: BoxShape.circle),
                  child: Icon(Icons.check_rounded, color: p.background, size: 40),
                ),
              ),
              const SizedBox(height: Gap.md),
              Text('تقبّل الله طاعتك!', style: t.headlineSmall),
              const SizedBox(height: 2),
              Text(
                _pending > 0 ? 'سُجّل حضورك، وسيتزامن تلقائياً عند توفر الإنترنت.' : 'سُجّل حضورك لهذا الفجر.',
                style: t.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ]),
          ),
        );
    }
  }
}

class _StageCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;
  final String? secondary;
  final VoidCallback? onSecondary;

  const _StageCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
    this.secondary,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FajrCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: Gap.sm),
          Expanded(child: Text(title, style: t.titleMedium)),
        ]),
        const SizedBox(height: Gap.sm),
        Text(message, style: t.bodyMedium),
        const SizedBox(height: Gap.md),
        FajrButton(label: action, onPressed: onAction),
        if (secondary != null) ...[
          const SizedBox(height: Gap.xs),
          Center(child: FajrButton.plain(label: secondary!, onPressed: onSecondary)),
        ],
      ]),
    );
  }
}

/// Countdown to the next Fajr window, or the time left while it is open.
class _FajrWindowCard extends StatelessWidget {
  final List<FajrDayWindow> schedule;
  final DateTime now;

  const _FajrWindowCard({required this.schedule, required this.now});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final ms = now.millisecondsSinceEpoch;
    FajrDayWindow? current;
    FajrDayWindow? next;
    for (final w in schedule) {
      if (ms >= w.adhanUtcMs && ms <= w.windowClosesUtcMs) current = w;
      if (w.adhanUtcMs > ms && (next == null || w.adhanUtcMs < next.adhanUtcMs)) next = w;
    }

    String title;
    String big;
    double progress;
    if (current != null) {
      final left = Duration(milliseconds: current.windowClosesUtcMs - ms);
      title = 'نافذة الفجر مفتوحة الآن';
      big = _fmt(left);
      progress = 1 - left.inMilliseconds / math.max(1, current.windowClosesUtcMs - current.adhanUtcMs);
    } else if (next != null) {
      final left = Duration(milliseconds: next.adhanUtcMs - ms);
      title = 'أذان الفجر بعد';
      big = _fmt(left);
      progress = (1 - left.inMinutes / (24 * 60)).clamp(0.0, 1.0);
    } else {
      title = 'مواعيد الفجر';
      big = '—';
      progress = 0;
    }

    return FajrCard(
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleSmall?.copyWith(color: p.secondaryLabel)),
            const SizedBox(height: 2),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(big, style: t.displaySmall?.copyWith(fontFamily: 'NotoSansArabic', fontSize: 40, height: 1.15, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            if (schedule.isEmpty)
              Text('تظهر بعد أول مزامنة مع الإنترنت', style: t.bodySmall)
            else if (next != null && current == null)
              Text('الإقامة ${_clock(DateTime.fromMillisecondsSinceEpoch(next.iqamahUtcMs))}', style: t.bodySmall),
            const SizedBox(height: Gap.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: progress),
                duration: Motion.of(context, const Duration(milliseconds: 900)),
                curve: Motion.enter,
                builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 6, backgroundColor: p.surfaceRaised, color: p.accent),
              ),
            ),
          ]),
        ),
        const SizedBox(width: Gap.md),
        // The sun rises in its own tile as Fajr approaches.
        ClipPath(
          clipper: ShapeBorderClipper(shape: continuous(Radii.tile)),
          child: SizedBox(
            width: 116,
            height: 116,
            child: DawnHorizon(height: 116, progress: current != null ? 1 : 0.35 + 0.65 * progress),
          ),
        ),
      ]),
    );
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _fmt(Duration d) =>
      d.inHours > 0 ? '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}' : '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';
  static String _clock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
}

class _StreakCard extends StatelessWidget {
  final int streak;
  final String? hint;
  const _StreakCard({required this.streak, this.hint});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final tier = FajrTiers.forDays(streak);
    final week = streak == 0 ? 0 : (streak % 7 == 0 ? 7 : streak % 7);
    return FajrCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ProgressRing(
            value: FajrTiers.progress(streak),
            size: 88,
            stroke: 9,
            center: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedNumber(value: streak, style: t.headlineMedium?.copyWith(height: 1)),
              Text('يوم', style: t.labelSmall),
            ]),
          ),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tier.title, style: t.headlineSmall),
              const SizedBox(height: 2),
              Text(tier.encouragement, style: t.bodyMedium),
              if (tier.nextAt != null) ...[
                const SizedBox(height: 4),
                Text('${tier.nextAt! - streak} يوم للمرتبة التالية', style: t.labelMedium?.copyWith(color: p.accentText)),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: Gap.md),
        Semantics(
          label: 'هذا الأسبوع: $week من 7',
          child: Row(
            children: List.generate(7, (i) {
              final on = i < week;
              return Expanded(
                child: AnimatedContainer(
                  duration: Motion.of(context, Duration(milliseconds: 260 + i * 40)),
                  curve: Motion.enter,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  height: 10,
                  decoration: BoxDecoration(color: on ? p.accent : p.surfaceRaised, borderRadius: BorderRadius.circular(99)),
                ),
              );
            }),
          ),
        ),
        if (hint != null && hint!.isNotEmpty) ...[
          const SizedBox(height: Gap.md),
          Row(children: [
            Icon(Icons.tips_and_updates_rounded, size: 18, color: p.accentText),
            const SizedBox(width: 6),
            Expanded(child: Text(hint!, style: t.bodySmall?.copyWith(color: p.label))),
          ]),
        ],
      ]),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickAction({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return FajrCard(
      onTap: onTap,
      padding: const EdgeInsets.all(Gap.md),
      radius: Radii.tile,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: p.accentText, size: 28),
        const SizedBox(height: Gap.sm),
        Text(title, style: t.titleSmall),
        Text(subtitle, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}

/// Expanding rings while the Bluetooth sweep runs.
class _Radar extends StatefulWidget {
  const _Radar();
  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!Motion.reduced(context) && !_c.isAnimating) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return SizedBox(
      width: 120,
      height: 120,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Stack(alignment: Alignment.center, children: [
          for (var i = 0; i < 3; i++)
            Builder(builder: (_) {
              final v = (_c.value + i / 3) % 1;
              return Transform.scale(
                scale: 0.3 + v * 0.7,
                child: Container(
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.accent.withValues(alpha: 1 - v), width: 2)),
                ),
              );
            }),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
            child: Icon(Icons.bluetooth_searching_rounded, color: p.onAccent),
          ),
        ]),
      ),
    );
  }
}
