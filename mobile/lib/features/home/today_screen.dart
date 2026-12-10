import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../app/checkin_engine.dart';
import '../../core/api/models.dart';
import '../../core/sync/offline_outbox_service.dart';
import '../../core/time/offline_clock_service.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../assist/assist_sheet.dart';
import '../face/face_scan_screen.dart';
import 'tiers.dart';

enum CheckinStage {
  idle,
  scanning,
  bluetoothOff,
  qrFallback,
  face,
  saving,
  savedLocal,
  pendingApproval,
  approved,
  rejected,
}

/// "Today": the Fajr window readiness, the one-tap check-in, and the confirmed streak.
class TodayScreen extends StatefulWidget {
  /// Clock override for tests/goldens.
  final DateTime Function()? now;
  const TodayScreen({super.key, this.now});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  UserSession? _session;
  CheckinStage _stage = CheckinStage.idle;
  int _pending = 0;
  PointsSummary? _points;
  List<FajrDayWindow> _schedule = const [];
  Timer? _ticker;
  String? _faceError;
  String? _rejectionReason;
  bool _celebrate = false;

  DateTime get _now => widget.now?.call() ?? DateTime.now();

  ({FajrDayWindow? active, FajrDayWindow? next}) _windowState() {
    final ms = _now.millisecondsSinceEpoch;
    FajrDayWindow? current;
    FajrDayWindow? next;
    for (final w in _schedule) {
      if (ms >= w.adhanUtcMs && ms <= w.windowClosesUtcMs) current = w;
      if (w.adhanUtcMs > ms && (next == null || w.adhanUtcMs < next.adhanUtcMs)) next = w;
    }
    return (active: current, next: next);
  }

  bool get _canCheckIn => _schedule.isEmpty || _windowState().active != null;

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
    final session = s.session.session ?? _session;
    if (session == null) return;
    _session = session;
    s.checkin.startAutoSync(_onSyncReport);

    final results = await Future.wait<Object?>([
      s.checkin.todayCheckinState(session.userId),
      s.checkin.pendingCount(),
      s.backend.cachedSchedule(),
    ]);
    if (!mounted) return;
    final todayState = results[0] as TodayCheckinState;
    final pending = results[1] as int;
    final schedule = results[2] as List<FajrDayWindow>;
    setState(() {
      _pending = pending;
      _schedule = schedule;
      _applyTodayState(todayState);
    });
    await _refreshPoints();
  }

  void _applyTodayState(TodayCheckinState state) {
    switch (state.status) {
      case TodayCheckinStatus.approved:
        _stage = CheckinStage.approved;
        _rejectionReason = null;
      case TodayCheckinStatus.pendingApproval:
        _stage = CheckinStage.pendingApproval;
        _rejectionReason = null;
      case TodayCheckinStatus.savedLocally:
        _stage = CheckinStage.savedLocal;
        _rejectionReason = null;
      case TodayCheckinStatus.rejected:
        _stage = CheckinStage.rejected;
        _rejectionReason = state.rejectionReason;
      case TodayCheckinStatus.none:
        if (_stage == CheckinStage.savedLocal ||
            _stage == CheckinStage.pendingApproval ||
            _stage == CheckinStage.approved ||
            _stage == CheckinStage.rejected) {
          _stage = CheckinStage.idle;
        }
    }
  }

  Future<void> _refreshPoints() async {
    final s = context.services;
    if (s.session.session == null) return;
    try {
      final pts = await s.backend.fetchMyPoints();
      if (!mounted) return;
      setState(() {
        _points = pts;
        if (pts.attendedToday) {
          _stage = CheckinStage.approved;
          _rejectionReason = null;
        }
      });
    } catch (_) {
      // offline: keep showing the last confirmed streak
    }
  }

  Future<void> _onSyncReport(OutboxSyncReport report) async {
    await _refreshPending();
    if (!mounted) return;
    final self = report.selfOutcome;
    if (self != null) {
      if (self.isApproved) {
        setState(() {
          _stage = CheckinStage.approved;
          _celebrate = true;
          _rejectionReason = null;
        });
        showFajrToast(context, 'تم اعتماد حضورك لهذا الفجر!', icon: Icons.verified_rounded);
        await _refreshPoints();
      } else if (self.isRejected) {
        setState(() {
          _stage = CheckinStage.rejected;
          _rejectionReason = self.rejectionReason;
        });
        showFajrToast(
          context,
          OfflineOutboxService.describeRejectionReason(self.rejectionReason),
          error: true,
          icon: Icons.error_outline_rounded,
        );
      } else {
        setState(() {
          _stage = CheckinStage.pendingApproval;
          _rejectionReason = null;
        });
        showFajrToast(context, 'وصل تسجيلك للخادم وبانتظار اعتماد النصاب', icon: Icons.hourglass_top_rounded);
      }
      return;
    }

    final rejectedAssist = report.assistedOutcomes.where((a) => a.isRejected).toList();
    if (rejectedAssist.isNotEmpty) {
      showFajrToast(
        context,
        OfflineOutboxService.describeRejectionReason(rejectedAssist.first.reason),
        error: true,
        icon: Icons.error_outline_rounded,
      );
      return;
    }

    if (report.syncedRecords > 0) {
      showFajrToast(context, 'تم إرسال ${report.syncedRecords} تسجيل للمراجعة', icon: Icons.cloud_done_rounded);
    }
  }

  Future<void> _refreshPending() async {
    if (!mounted) return;
    final c = await context.services.checkin.pendingCount();
    if (mounted) setState(() => _pending = c);
  }

  Future<void> _startCheckin() async {
    final s = context.services;
    final session = s.session.session ?? _session;
    if (session == null || !_canCheckIn) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _stage = CheckinStage.scanning;
      _faceError = null;
      _rejectionReason = null;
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
    final session = s.session.session ?? _session;
    if (session == null) return;
    final sighting = await s.openPeerQr(context, session);
    if (sighting == null || !mounted) return;
    s.checkin.addPeerSighting(sighting);
    HapticFeedback.lightImpact();
    if (_canCheckIn) {
      setState(() => _stage = CheckinStage.face);
    }
  }

  Future<void> _confirmFace() async {
    final s = context.services;
    final session = s.session.session ?? _session;
    if (session == null || !_canCheckIn) return;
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
      HapticFeedback.mediumImpact();
      final latestState = await s.checkin.todayCheckinState(session.userId);
      await _refreshPending();
      if (!mounted) return;
      setState(() {
        if (latestState.status == TodayCheckinStatus.approved) {
          _stage = CheckinStage.approved;
          _celebrate = true;
        } else if (latestState.status == TodayCheckinStatus.pendingApproval) {
          _stage = CheckinStage.pendingApproval;
        } else if (latestState.status == TodayCheckinStatus.rejected) {
          _stage = CheckinStage.rejected;
          _rejectionReason = latestState.rejectionReason;
        } else {
          _stage = CheckinStage.savedLocal;
        }
      });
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

  ({String label, Color color, IconData icon}) _singleStatusPill(
    FajrPalette p,
    ({FajrDayWindow? active, FajrDayWindow? next}) window,
  ) {
    switch (_stage) {
      case CheckinStage.approved:
        return (label: 'تم الاعتماد', color: p.success, icon: Icons.verified_rounded);
      case CheckinStage.rejected:
        return (label: 'لم يُعتمد', color: p.danger, icon: Icons.error_outline_rounded);
      case CheckinStage.savedLocal:
        return (
          label: _pending > 0 ? 'حُفظ محلياً' : 'بانتظار الاعتماد',
          color: p.warning,
          icon: Icons.cloud_upload_rounded,
        );
      case CheckinStage.pendingApproval:
        return (label: 'بانتظار النصاب', color: p.info, icon: Icons.hourglass_top_rounded);
      default:
        if (_pending > 0) {
          return (label: '$_pending بانتظار المزامنة', color: p.warning, icon: Icons.cloud_upload_rounded);
        }
        if (window.active != null) {
          return (label: 'النافذة مفتوحة', color: p.success, icon: Icons.wb_twilight_rounded);
        }
        if (_schedule.isNotEmpty) {
          return (label: 'النافذة مغلقة', color: p.secondaryLabel, icon: Icons.schedule_rounded);
        }
        return (label: 'بانتظار المزامنة', color: p.secondaryLabel, icon: Icons.sync_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final live = context.services.session.session;
    if (live != null) _session = live;
    final session = live ?? _session;
    if (session == null) return const SizedBox.shrink();

    // Confirmed streak only — never increment optimistically before server approval.
    final confirmedStreak = _points?.currentStreak ?? session.currentStreak;
    final window = _windowState();
    final pill = _singleStatusPill(p, window);
    final streakHint = _points?.hint ??
        (_stage == CheckinStage.savedLocal || _stage == CheckinStage.pendingApproval
            ? 'السلسلة والنقاط تُحدَّث بعد اعتماد الحضور من الخادم.'
            : null);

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
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(_greeting(), style: t.bodyMedium),
                          Text(session.firstName, style: t.displaySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 2),
                          Row(children: [
                            Icon(Icons.mosque_rounded, size: 14, color: p.secondaryLabel),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                session.mosqueName,
                                style: t.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ]),
                        ]),
                      ),
                      const SizedBox(width: Gap.sm),
                      Flexible(
                        flex: 0,
                        child: StatusPill(label: pill.label, color: pill.color, icon: pill.icon),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Gap.md),
                // Decision-first hero: Fajr window readiness paired directly with check-in action.
                FadeSlideIn(
                  index: 1,
                  child: FajrCard(
                    color: switch (_stage) {
                      CheckinStage.approved => p.successSoft,
                      CheckinStage.savedLocal => p.accentSoft,
                      CheckinStage.pendingApproval => p.info.withValues(alpha: 0.12),
                      CheckinStage.rejected => p.danger.withValues(alpha: 0.12),
                      _ => null,
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _FajrWindowStrip(
                          active: window.active,
                          next: window.next,
                          hasSchedule: _schedule.isNotEmpty,
                          now: _now,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Gap.md),
                          child: Divider(height: 1, color: p.separator),
                        ),
                        AnimatedSize(
                          duration: Motion.of(context, Motion.medium),
                          curve: Motion.enter,
                          child: AnimatedSwitcher(
                            duration: Motion.of(context, const Duration(milliseconds: 300)),
                            switchInCurve: Motion.enter,
                            transitionBuilder: (c, a) => FadeTransition(
                              opacity: a,
                              child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: c),
                            ),
                            child: KeyedSubtree(
                              key: ValueKey('$_stage-${_canCheckIn ? "open" : "closed"}'),
                              child: _checkinBody(p, t, window),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: Gap.md),
                FadeSlideIn(index: 2, child: _StreakCard(streak: confirmedStreak, hint: streakHint)),
                const SizedBox(height: Gap.md),
                FadeSlideIn(
                  index: 3,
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

  Widget _checkinBody(
    FajrPalette p,
    TextTheme t,
    ({FajrDayWindow? active, FajrDayWindow? next}) window,
  ) {
    switch (_stage) {
      case CheckinStage.idle:
        if (!_canCheckIn) {
          final nextTime = window.next != null
              ? _FajrWindowStrip.clock(DateTime.fromMillisecondsSinceEpoch(window.next!.adhanUtcMs))
              : null;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              nextTime != null ? 'لم تفتح نافذة الفجر بعد' : 'أُغلقت نافذة الفجر لليوم',
              style: t.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              nextTime != null
                  ? 'يُفتح التسجيل تلقائياً عند أذان الفجر الساعة $nextTime.'
                  : 'نلتقي فجر الغد بإذن الله عند أذان الفجر.',
              style: t.bodySmall,
            ),
            const SizedBox(height: Gap.md),
            FajrButton(
              label: nextTime != null ? 'لم تفتح نافذة الفجر بعد' : 'أُغلقت نافذة الفجر لليوم',
              icon: Icons.schedule_rounded,
              onPressed: null,
            ),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FajrButton(label: 'سجّل حضور الفجر', icon: Icons.touch_app_rounded, onPressed: _startCheckin),
          const SizedBox(height: Gap.xs),
          Text(
            _schedule.isEmpty
                ? 'تُحفظ البصمة محلياً ويُتحقق من نافذة الفجر عند المزامنة.'
                : 'يعمل بدون إنترنت داخل المسجد — يُعتمد بعد المزامنة مع الخادم.',
            style: t.bodySmall,
            textAlign: TextAlign.center,
          ),
        ]);
      case CheckinStage.scanning:
        return Column(children: [
          const _Radar(),
          const SizedBox(height: Gap.md),
          Text('نتأكد من وجودك في المسجد…', style: t.titleMedium),
          const SizedBox(height: 2),
          Text('نبحث عن هواتف المصلين حولك عبر البلوتوث', style: t.bodySmall, textAlign: TextAlign.center),
        ]);
      case CheckinStage.bluetoothOff:
        return _StageSection(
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
        return _StageSection(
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
        return _StageSection(
          icon: Icons.face_retouching_natural_rounded,
          color: p.success,
          title: 'وجدنا المسجد — خطوة أخيرة',
          message: _faceError ?? 'أكّد أنك أنت بمسح سريع للوجه (بدون حفظ أي صورة).',
          action: 'تأكيد بالوجه',
          onAction: _confirmFace,
        );
      case CheckinStage.saving:
        return const Center(child: Padding(padding: EdgeInsets.all(Gap.md), child: CircularProgressIndicator.adaptive()));
      case CheckinStage.savedLocal:
        return Column(children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(color: p.warning.withValues(alpha: 0.2), shape: BoxShape.circle),
            child: Icon(Icons.cloud_upload_rounded, color: p.warning, size: 32),
          ),
          const SizedBox(height: Gap.sm),
          Text('حُفظ حضورك على الهاتف', style: t.headlineSmall, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            'لم يُعتمد بعد — سيتزامن تلقائياً فور توفر الإنترنت، وتُضاف النقاط والسلسلة بعد الاعتماد من الخادم.',
            style: t.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ]);
      case CheckinStage.pendingApproval:
        return Column(children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(color: p.info.withValues(alpha: 0.2), shape: BoxShape.circle),
            child: Icon(Icons.hourglass_top_rounded, color: p.info, size: 32),
          ),
          const SizedBox(height: Gap.sm),
          Text('بانتظار اعتماد الحضور', style: t.headlineSmall, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            'وصل تسجيلك للخادم وبانتظار إكمال نصاب المسجد أو مراجعة المشرف — تُضاف النقاط عند الاعتماد.',
            style: t.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ]);
      case CheckinStage.approved:
        return ConfettiBurst(
          play: _celebrate,
          child: Column(children: [
            PopIn(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: p.success, shape: BoxShape.circle),
                child: Icon(Icons.check_rounded, color: p.background, size: 36),
              ),
            ),
            const SizedBox(height: Gap.sm),
            Text('تم اعتماد حضورك!', style: t.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(
              'تقبّل الله طاعتك — أُضيف حضورك ونقاطك لهذا الفجر.',
              style: t.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ]),
        );
      case CheckinStage.rejected:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.18), shape: BoxShape.circle),
              child: Icon(Icons.error_outline_rounded, color: p.danger),
            ),
            const SizedBox(width: Gap.sm),
            Expanded(child: Text('لم يُعتمد التسجيل', style: t.titleMedium)),
          ]),
          const SizedBox(height: Gap.xs),
          Text(OfflineOutboxService.describeRejectionReason(_rejectionReason), style: t.bodyMedium),
          if (_canCheckIn) ...[
            const SizedBox(height: Gap.md),
            FajrButton(label: 'إعادة المحاولة', icon: Icons.refresh_rounded, onPressed: _startCheckin),
          ],
        ]);
    }
  }
}

class _StageSection extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;
  final String? secondary;
  final VoidCallback? onSecondary;

  const _StageSection({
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
          child: Icon(icon, color: color),
        ),
        const SizedBox(width: Gap.sm),
        Expanded(child: Text(title, style: t.titleMedium)),
      ]),
      const SizedBox(height: Gap.xs),
      Text(message, style: t.bodyMedium),
      const SizedBox(height: Gap.md),
      FajrButton(label: action, onPressed: onAction),
      if (secondary != null) ...[
        const SizedBox(height: Gap.xs),
        Center(child: FajrButton.plain(label: secondary!, onPressed: onSecondary)),
      ],
    ]);
  }
}

/// Compact Fajr window readiness strip inside the primary hero card.
class _FajrWindowStrip extends StatelessWidget {
  final FajrDayWindow? active;
  final FajrDayWindow? next;
  final bool hasSchedule;
  final DateTime now;

  const _FajrWindowStrip({
    required this.active,
    required this.next,
    required this.hasSchedule,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final ms = now.millisecondsSinceEpoch;

    String title;
    String big;
    double progress;
    if (active != null) {
      final left = Duration(milliseconds: active!.windowClosesUtcMs - ms);
      title = 'نافذة الفجر مفتوحة الآن';
      big = _fmt(left);
      progress = 1 - left.inMilliseconds / math.max(1, active!.windowClosesUtcMs - active!.adhanUtcMs);
    } else if (next != null) {
      final left = Duration(milliseconds: next!.adhanUtcMs - ms);
      title = 'أذان الفجر بعد';
      big = _fmt(left);
      progress = (1 - left.inMinutes / (24 * 60)).clamp(0.0, 1.0);
    } else {
      title = 'مواعيد الفجر';
      big = '—';
      progress = 0;
    }

    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.titleSmall?.copyWith(color: p.secondaryLabel)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                big,
                style: t.displaySmall?.copyWith(
                  fontFamily: 'NotoSansArabic',
                  fontSize: 34,
                  height: 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          if (!hasSchedule)
            Text('تظهر المواعيد بعد أول مزامنة مع الإنترنت', style: t.bodySmall)
          else if (active != null)
            Text('الإقامة ${clock(DateTime.fromMillisecondsSinceEpoch(active!.iqamahUtcMs))}', style: t.bodySmall)
          else if (next != null)
            Text('الإقامة ${clock(DateTime.fromMillisecondsSinceEpoch(next!.iqamahUtcMs))}', style: t.bodySmall),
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
      ClipPath(
        clipper: ShapeBorderClipper(shape: continuous(Radii.tile)),
        child: SizedBox(
          width: 84,
          height: 84,
          child: DawnHorizon(height: 84, progress: active != null ? 1 : 0.35 + 0.65 * progress),
        ),
      ),
    ]);
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _fmt(Duration d) =>
      d.inHours > 0 ? '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}' : '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';
  static String clock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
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
