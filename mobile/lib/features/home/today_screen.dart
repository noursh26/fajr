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
import '../../design/scene.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../assist/assist_sheet.dart';
import '../face/face_scan_screen.dart';
import 'tiers.dart';

enum CheckinStage {
  idle,
  scanning,
  locating,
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

class _TodayScreenState extends State<TodayScreen> with WidgetsBindingObserver {
  UserSession? _session;
  CheckinStage _stage = CheckinStage.idle;
  int _pending = 0;
  PointsSummary? _points;
  List<FajrDayWindow> _schedule = const [];
  Timer? _ticker;
  String? _faceError;
  String? _gpsError;
  bool _viaGps = false;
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

  /// The light of the hero scene follows the journey, so the state is read at a glance.
  ScenePhase _phase(({FajrDayWindow? active, FajrDayWindow? next}) window) {
    switch (_stage) {
      case CheckinStage.approved:
        return ScenePhase.approved;
      case CheckinStage.rejected:
        return ScenePhase.missed;
      case CheckinStage.saving:
      case CheckinStage.savedLocal:
      case CheckinStage.pendingApproval:
        return ScenePhase.awaiting;
      default:
        break;
    }
    final active = window.active;
    if (active != null) return active.isTest ? ScenePhase.test : ScenePhase.open;
    final next = window.next;
    if (next != null && next.adhanUtcMs - _now.millisecondsSinceEpoch < const Duration(hours: 1).inMilliseconds) {
      return ScenePhase.preDawn;
    }
    return ScenePhase.night;
  }

  static String _sceneImage(ScenePhase phase) => switch (phase) {
        ScenePhase.approved => BrandArt.courtyard,
        ScenePhase.open || ScenePhase.test || ScenePhase.awaiting => BrandArt.firstLight,
        _ => BrandArt.sanctuary,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the app (e.g. after a supervisor started test mode) pulls a fresh pack.
    if (state == AppLifecycleState.resumed) _load(network: true);
  }

  /// [network]: also download a fresh offline pack (schedule, test mode, roster).
  /// Offline this silently falls back to the cached pack.
  Future<void> _load({bool network = false}) async {
    final s = context.services;
    final cached = s.session.session ?? _session;
    if (cached == null) return;
    var session = cached;
    if (network) {
      try {
        final updated = await s.backend.refreshSession(session);
        if (!mounted) return;
        if (s.session.session?.userId == updated.userId) s.session.set(updated);
        session = updated;
      } catch (_) {
        // offline — keep the cached pack
      }
    }
    if (!mounted) return;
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
      _gpsError = null;
      _viaGps = false;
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

  /// One phone alone in the mosque: no Bluetooth peer and no QR to scan. The GPS fix alone
  /// is sent; the server approves it at once only for absolutely-trusted accounts or in test
  /// mode, and queues everyone else for a supervisor instead of rejecting them.
  Future<void> _checkinByGps() async {
    if (!_canCheckIn) return;
    final back = _stage;
    setState(() {
      _stage = CheckinStage.locating;
      _gpsError = null;
    });
    final ok = await context.services.checkin.prepareGpsOnly();
    if (!mounted) return;
    setState(() {
      if (ok) {
        _viaGps = true;
        _faceError = null;
        _stage = CheckinStage.face;
      } else {
        _stage = back;
        _gpsError = 'تعذّر تحديد موقعك — فعّل خدمة الموقع (GPS) واسمح للتطبيق بالوصول إليه، واقترب من نافذة أو باب المسجد ثم حاول مجدداً.';
      }
    });
    if (ok) HapticFeedback.lightImpact();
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
      setState(() {
        _viaGps = false;
        _stage = CheckinStage.face;
      });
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
          if (window.active!.isTest) {
            return (label: 'نافذة تجريبية', color: p.info, icon: Icons.science_rounded);
          }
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
    final phase = _phase(window);
    final streakHint = _points?.hint ??
        (_stage == CheckinStage.savedLocal || _stage == CheckinStage.pendingApproval
            ? 'السلسلة والنقاط تُحدَّث بعد اعتماد الحضور من الخادم.'
            : null);

    return RefreshIndicator.adaptive(
      onRefresh: () => _load(network: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverSafeArea(
            bottom: false,
            sliver: SliverPadding(
              padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, 120),
              sliver: SliverList.list(children: [
                FadeSlideIn(
                  child: _TodayHero(
                    phase: phase,
                    image: _sceneImage(phase),
                    greeting: _greeting(),
                    name: session.firstName,
                    mosque: session.mosqueName,
                    pill: pill,
                    isTest: window.active?.isTest ?? false,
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
          StateGlyph(state: GlyphState.searching, color: p.accent, size: 120),
          const SizedBox(height: Gap.md),
          Text('نتأكد من وجودك في المسجد…', style: t.titleMedium),
          const SizedBox(height: 2),
          Text('نبحث عن هواتف المصلين حولك عبر البلوتوث', style: t.bodySmall, textAlign: TextAlign.center),
        ]);
      case CheckinStage.locating:
        return Column(children: [
          StateGlyph(state: GlyphState.searching, color: p.accent, size: 120),
          const SizedBox(height: Gap.md),
          Text('نحدّد موقعك عبر GPS…', style: t.titleMedium),
          const SizedBox(height: 2),
          Text('قد يستغرق ذلك حتى ١٥ ثانية داخل المسجد', style: t.bodySmall, textAlign: TextAlign.center),
        ]);
      case CheckinStage.bluetoothOff:
        return _StageSection(
          glyph: GlyphState.bluetoothOff,
          icon: Icons.bluetooth_disabled_rounded,
          color: p.warning,
          title: 'شغّل البلوتوث',
          message: 'نستخدم البلوتوث للتحقق من وجودك في المسجد. فعّل البلوتوث واسمح بإذن الأجهزة القريبة ثم حاول مجدداً.',
          action: 'حاول مجدداً',
          onAction: _startCheckin,
          secondary: 'أكمل بمسح رمز QR',
          onSecondary: () => setState(() => _stage = CheckinStage.qrFallback),
          tertiary: 'لا أحد معي — سجّل بموقعي (GPS)',
          onTertiary: _checkinByGps,
          error: _gpsError,
        );
      case CheckinStage.qrFallback:
        return _StageSection(
          glyph: GlyphState.peerNeeded,
          icon: Icons.qr_code_scanner_rounded,
          color: p.info,
          title: 'لم نجد أحداً حولك',
          message: 'امسح رمز QR من هاتف صديق أو المشرف بجانبك لإثبات وجودك.',
          action: 'مسح رمز QR',
          onAction: _scanPeerQr,
          secondary: 'ابحث مرة أخرى',
          onSecondary: _startCheckin,
          tertiary: 'لا أحد معي — سجّل بموقعي (GPS)',
          onTertiary: _checkinByGps,
          error: _gpsError,
        );
      case CheckinStage.face:
        return _StageSection(
          glyph: GlyphState.face,
          icon: Icons.face_retouching_natural_rounded,
          color: p.success,
          title: _viaGps ? 'موقعك داخل المسجد — خطوة أخيرة' : 'وجدنا المسجد — خطوة أخيرة',
          message: _faceError ??
              (_viaGps
                  ? 'أكّد أنك أنت بمسح سريع للوجه. التسجيل بالموقع وحده يُعتمد فوراً لأصحاب الثقة المطلقة وفي وضع الاختبار، ولغيرهم يُرسل لمراجعة المشرف.'
                  : 'أكّد أنك أنت بمسح سريع للوجه (بدون حفظ أي صورة).'),
          action: 'تأكيد بالوجه',
          onAction: _confirmFace,
        );
      case CheckinStage.saving:
        return Column(children: [
          StateGlyph(state: GlyphState.sealing, color: p.accent),
          const SizedBox(height: Gap.sm),
          Text('نوقّع تسجيلك ونحفظه…', style: t.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 2),
          Text('توقيع رقمي على هاتفك — لا تُغلق التطبيق', style: t.bodySmall, textAlign: TextAlign.center),
        ]);
      case CheckinStage.savedLocal:
        return Column(children: [
          StateGlyph(state: GlyphState.savedLocal, color: p.warning, size: 84),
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
          StateGlyph(state: GlyphState.awaitingQuorum, color: p.info, size: 92),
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
            StateGlyph(state: GlyphState.approved, color: p.success, size: 96),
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
            StateGlyph(state: GlyphState.rejected, color: p.danger, size: 56),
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
  final GlyphState glyph;
  final IconData icon;
  final Color color;
  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;
  final String? secondary;
  final VoidCallback? onSecondary;
  final String? tertiary;
  final VoidCallback? onTertiary;
  final String? error;

  const _StageSection({
    required this.glyph,
    required this.icon,
    required this.color,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
    this.secondary,
    this.onSecondary,
    this.tertiary,
    this.onTertiary,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        StateGlyph(state: glyph, color: color, size: 56),
        const SizedBox(width: Gap.sm),
        Expanded(child: Text(title, style: t.titleMedium)),
      ]),
      const SizedBox(height: Gap.xs),
      Text(message, style: t.bodyMedium),
      if (error != null) ...[
        const SizedBox(height: Gap.xs),
        Text(error!, style: t.bodySmall?.copyWith(color: FajrPalette.of(context).danger)),
      ],
      const SizedBox(height: Gap.md),
      FajrButton(label: action, onPressed: onAction),
      if (secondary != null) ...[
        const SizedBox(height: Gap.xs),
        Center(child: FajrButton.plain(label: secondary!, onPressed: onSecondary)),
      ],
      if (tertiary != null) ...[
        Center(
          child: FajrButton.plain(label: tertiary!, icon: Icons.my_location_rounded, onPressed: onTertiary),
        ),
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
      title = active!.isTest ? 'نافذة التجربة مفتوحة' : 'نافذة الفجر مفتوحة الآن';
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
          else if (active != null && active!.isTest)
            Text('تجربة — يستطيع المشرف حذف سجلاتها لاحقاً', style: t.bodySmall)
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

/// Photographic hero: the light of the scene is the day's status.
class _TodayHero extends StatelessWidget {
  final ScenePhase phase;
  final String image;
  final String greeting;
  final String name;
  final String mosque;
  final ({String label, Color color, IconData icon}) pill;
  final bool isTest;

  const _TodayHero({
    required this.phase,
    required this.image,
    required this.greeting,
    required this.name,
    required this.mosque,
    required this.pill,
    required this.isTest,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    const onImage = Color(0xFFFFF7EA);
    return FajrScene(
      phase: phase,
      image: image,
      height: 196,
      child: Padding(
        padding: const EdgeInsets.all(Gap.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Spacer(),
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(CurvedAnimation(parent: a, curve: Motion.pop)), child: c),
              ),
              child: _GlassPill(key: ValueKey(pill.label), label: pill.label, icon: pill.icon, color: pill.color),
            ),
          ]),
          const Spacer(),
          if (isTest) ...[
            const _TestModeBanner(),
            const SizedBox(height: Gap.xs),
          ],
          Text(greeting, style: t.bodyMedium?.copyWith(color: onImage.withValues(alpha: 0.85))),
          Text(
            name,
            style: t.displaySmall?.copyWith(color: onImage, height: 1.1),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Row(children: [
            Icon(Icons.mosque_rounded, size: 14, color: onImage.withValues(alpha: 0.8)),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                mosque,
                style: t.bodySmall?.copyWith(color: onImage.withValues(alpha: 0.8)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _GlassPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  const _GlassPill({super.key, required this.label, required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    // On dark glass, low-luminance state colours (e.g. the grey "closed") lose
    // contrast: lift them toward white while keeping their hue.
    final ink = color.computeLuminance() < 0.3 ? Color.lerp(color, Colors.white, 0.65)! : color;
    return Semantics(
      liveRegion: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: ShapeDecoration(
          color: const Color(0xCC0B1218),
          shape: StadiumBorder(side: BorderSide(color: ink.withValues(alpha: 0.6))),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: ink),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ink, height: 1.2)),
        ]),
      ),
    );
  }
}

/// Shown while a supervisor's test window is live: tells the user plainly that
/// this is a rehearsal, so a later purge of these records never surprises them.
class _TestModeBanner extends StatelessWidget {
  const _TestModeBanner();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: ShapeDecoration(color: const Color(0xFF6A4CC2).withValues(alpha: 0.85), shape: const StadiumBorder()),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.science_rounded, size: 14, color: Colors.white),
          SizedBox(width: 6),
          Text('وضع تجريبي — جرّب التسجيل الآن', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
        ]),
      ),
    );
  }
}
