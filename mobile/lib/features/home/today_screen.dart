import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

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

  /// Until the prayer times are read nothing is open: an empty list must never mean "open".
  bool _scheduleLoaded = false;
  Timer? _ticker;
  String? _faceError;
  String? _gpsError;
  bool _viaGps = false;
  String? _rejectionReason;
  bool _celebrate = false;
  final ScrollController _scroll = ScrollController();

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

  /// Check-in, the QR code and friend check-in exist only inside a Fajr window.
  bool get _canCheckIn => _scheduleLoaded && _schedule.isNotEmpty && _windowState().active != null;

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
    _scroll.dispose();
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
      _scheduleLoaded = true;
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
    if (session == null || !_canCheckIn) return;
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
    if (!_canCheckIn) return;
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

    final isTest = window.active?.isTest ?? false;
    final ring = _ringState(window);

    return Stack(children: [
      // The day's photograph, as a soft backdrop behind the whole screen: fixed at the
      // top, edges dissolved into the background, and it melts away as you scroll.
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        // The whole picture, edge to edge: its height follows its own proportions (≈ 9:16)
        // so the lit doorway at the bottom of the photo is never cropped away.
        height: math.min(MediaQuery.sizeOf(context).width * 16 / 9, MediaQuery.sizeOf(context).height * 0.9),
        child: _ScrollBackdrop(controller: _scroll, phase: phase, image: _sceneImage(phase)),
      ),
      RefreshIndicator.adaptive(
        onRefresh: () => _load(network: true),
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverSafeArea(
              bottom: false,
              sliver: SliverPadding(
                padding: const EdgeInsets.fromLTRB(Gap.screen, Gap.md, Gap.screen, 120),
                sliver: SliverList.list(children: [
                  FadeSlideIn(
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: Motion.of(context, Motion.medium),
                        transitionBuilder: (c, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(CurvedAnimation(parent: a, curve: Motion.pop)), child: c),
                        ),
                        child: _GlassPill(key: ValueKey(pill.label), label: pill.label, icon: pill.icon, color: pill.color),
                      ),
                    ),
                  ),
                  if (isTest) ...[
                    const SizedBox(height: Gap.xs),
                    const Center(child: _TestModeBanner()),
                  ],
                  const SizedBox(height: Gap.md),
                  // The countdown is the centre of the screen: a ring like a timer.
                  FadeSlideIn(
                    index: 1,
                    child: Center(
                      child: _CountdownRing(
                        title: ring.title,
                        digits: ring.digits,
                        caption: ring.caption,
                        remaining: ring.remaining,
                        color: ring.color,
                        live: window.active != null,
                      ),
                    ),
                  ),
                  const SizedBox(height: Gap.lg),
                  FadeSlideIn(
                    index: 2,
                    child: AnimatedSize(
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
                  ),
                  const SizedBox(height: Gap.lg),
                  FadeSlideIn(index: 3, child: _StreakCard(streak: confirmedStreak, hint: streakHint)),
                  // Friend check-in and the QR code only exist while the Fajr window is open.
                  if (_canCheckIn) ...[
                  const SizedBox(height: Gap.sm),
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
                  ],
                ]),
              ),
            ),
          ],
        ),
      ),
    ]);
  }

  /// What the countdown ring shows right now.
  ({String title, String digits, String? caption, double remaining, Color color}) _ringState(
    ({FajrDayWindow? active, FajrDayWindow? next}) window,
  ) {
    final p = FajrPalette.of(context);
    final ms = _now.millisecondsSinceEpoch;
    final active = window.active;
    final next = window.next;
    if (active != null) {
      final left = Duration(milliseconds: math.max(0, active.windowClosesUtcMs - ms));
      return (
        title: active.isTest ? 'نافذة التجربة تُغلق بعد' : 'نافذة الفجر تُغلق بعد',
        digits: _CountdownRing.fmt(left),
        caption: active.isTest
            ? 'تجربة — يستطيع المشرف حذف سجلاتها'
            : 'الإقامة ${_CountdownRing.clock(DateTime.fromMillisecondsSinceEpoch(active.iqamahUtcMs))}',
        remaining: left.inMilliseconds / math.max(1, active.windowClosesUtcMs - active.adhanUtcMs),
        color: active.isTest ? const Color(0xFF9B7BFF) : p.success,
      );
    }
    if (next != null) {
      final left = Duration(milliseconds: math.max(0, next.adhanUtcMs - ms));
      return (
        title: 'أذان الفجر بعد',
        digits: _CountdownRing.fmt(left),
        caption: 'الإقامة ${_CountdownRing.clock(DateTime.fromMillisecondsSinceEpoch(next.iqamahUtcMs))}',
        remaining: (left.inSeconds / const Duration(hours: 24).inSeconds).clamp(0.0, 1.0),
        color: p.accent,
      );
    }
    return (
      title: 'مواعيد الفجر',
      digits: '--:--',
      caption: _schedule.isEmpty ? 'تظهر بعد أول مزامنة مع الإنترنت' : null,
      remaining: 0,
      color: p.accent,
    );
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
              ? _CountdownRing.clock(DateTime.fromMillisecondsSinceEpoch(window.next!.adhanUtcMs))
              : null;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              !_scheduleLoaded
                  ? 'نقرأ مواقيت الصلاة…'
                  : _schedule.isEmpty
                      ? 'افتح التطبيق وأنت متصل بالإنترنت مرة واحدة لتنزيل مواقيت الفجر.'
                      : nextTime != null
                          ? 'يُفتح التسجيل تلقائياً عند أذان الفجر الساعة $nextTime.'
                          : 'نلتقي فجر الغد بإذن الله عند أذان الفجر.',
              style: t.bodyMedium?.copyWith(color: p.secondaryLabel),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Gap.md),
            FajrButton(
              label: !_scheduleLoaded || _schedule.isEmpty
                  ? 'التسجيل غير متاح الآن'
                  : nextTime != null
                      ? 'لم تفتح نافذة الفجر بعد'
                      : 'أُغلقت نافذة الفجر لليوم',
              icon: Icons.schedule_rounded,
              onPressed: null,
            ),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FajrButton(label: 'سجّل حضور الفجر', icon: Icons.touch_app_rounded, onPressed: _startCheckin),
          const SizedBox(height: Gap.xs),
          Text(
            'يعمل بدون إنترنت داخل المسجد — يُعتمد بعد المزامنة مع الخادم.',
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
          Center(child: StateGlyph(state: GlyphState.rejected, color: p.danger, size: 64)),
          const SizedBox(height: Gap.xs),
          Text('لم يُعتمد التسجيل', style: t.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(OfflineOutboxService.describeRejectionReason(_rejectionReason), style: t.bodyMedium, textAlign: TextAlign.center),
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
      Center(child: StateGlyph(state: glyph, color: color, size: 64)),
      const SizedBox(height: Gap.xs),
      Text(title, style: t.titleMedium, textAlign: TextAlign.center),
      const SizedBox(height: 4),
      Text(message, style: t.bodyMedium, textAlign: TextAlign.center),
      if (error != null) ...[
        const SizedBox(height: Gap.xs),
        Text(error!, style: t.bodySmall?.copyWith(color: FajrPalette.of(context).danger), textAlign: TextAlign.center),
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

/// Countdown in the style of a system timer: one calm ring that empties as the time
/// runs out, with the time in the middle. Only the digits that change move.
class _CountdownRing extends StatelessWidget {
  final String title;
  final String digits;
  final String? caption;

  /// 1 = full ring, 0 = empty.
  final double remaining;
  final Color color;

  /// The window is open now (the ring counts the time left to check in).
  final bool live;

  const _CountdownRing({
    required this.title,
    required this.digits,
    required this.caption,
    required this.remaining,
    required this.color,
    required this.live,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final size = math.min(280.0, width * 0.7);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.35);
    final digitSize = size * 0.19 / scale;
    return Semantics(
      label: '$title $digits',
      child: SizedBox.square(
        dimension: size,
        child: TweenAnimationBuilder<double>(
          // Draws itself in on first show, then follows the clock smoothly.
          tween: Tween(begin: 0, end: remaining.clamp(0.0, 1.0)),
          duration: Motion.of(context, const Duration(milliseconds: 1000)),
          curve: Motion.move,
          builder: (context, v, child) => CustomPaint(
            painter: _TimerRingPainter(value: v, color: color, track: p.label.withValues(alpha: 0.09)),
            child: child,
          ),
          child: Padding(
            padding: EdgeInsets.all(size * 0.14),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(title, style: t.titleSmall?.copyWith(color: p.secondaryLabel), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: _RollingDigits(
                  text: digits,
                  style: TextStyle(
                    fontFamily: 'NotoSansArabic',
                    fontSize: digitSize,
                    height: 1.1,
                    fontWeight: FontWeight.w400,
                    color: p.label,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (caption != null) ...[
                const SizedBox(height: 2),
                Text(caption!, style: t.bodySmall?.copyWith(color: live ? color : p.secondaryLabel), textAlign: TextAlign.center, maxLines: 2),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String fmt(Duration d) =>
      d.inHours > 0 ? '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}' : '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';
  static String clock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
}

class _TimerRingPainter extends CustomPainter {
  final double value;
  final Color color;
  final Color track;
  _TimerRingPainter({required this.value, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.035;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(rect, 0, math.pi * 2, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track);
    if (value <= 0) return;
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color);
  }

  @override
  bool shouldRepaint(_TimerRingPainter old) => old.value != value || old.color != color || old.track != track;
}

/// Time digits where only the digit that changes rolls up, like a system clock.
class _RollingDigits extends StatelessWidget {
  final String text;
  final TextStyle style;
  const _RollingDigits({required this.text, required this.style});

  @override
  Widget build(BuildContext context) {
    final dur = Motion.of(context, const Duration(milliseconds: 380));
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < text.length; i++)
          text[i] == ':'
              ? Text(':', style: style)
              : ClipRect(
                  child: AnimatedSwitcher(
                    duration: dur,
                    switchInCurve: Motion.enter,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (c, a) {
                      final incoming = c.key == ValueKey('$i${text[i]}');
                      final slide = Tween(begin: Offset(0, incoming ? 0.6 : -0.6), end: Offset.zero).animate(a);
                      return FadeTransition(opacity: a, child: SlideTransition(position: slide, child: c));
                    },
                    child: Text(text[i], key: ValueKey('$i${text[i]}'), style: style),
                  ),
                ),
      ]),
    );
  }
}

/// The day's photograph as a quiet backdrop: dissolved at the edges so it never fights
/// the content, held at the top, and on scroll it drifts slower than the content, softens
/// and fades. Pulling down stretches it slightly, like a system header.
class _ScrollBackdrop extends StatelessWidget {
  final ScrollController controller;
  final ScenePhase phase;
  final String image;
  const _ScrollBackdrop({required this.controller, required this.phase, required this.image});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = Motion.reduced(context);
    final missed = phase == ScenePhase.missed;
    final photo = AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 900)),
      layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]),
      child: ColorFiltered(
        key: ValueKey('$image-$missed'),
        colorFilter: missed
            ? const ColorFilter.matrix([0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0, 0, 0, 1, 0])
            : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
        child: Image.asset(image, fit: BoxFit.cover, alignment: Alignment.bottomCenter, gaplessPlayback: true, filterQuality: FilterQuality.medium),
      ),
    );
    // Nearly the whole photo shows as it is: only the last stretch melts into the page so
    // there is no hard edge, and a light veil keeps the timer readable over it.
    final masked = ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.82, 1.0],
      ).createShader(r),
      child: Stack(fit: StackFit.expand, children: [
        photo,
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: dark
                  ? const [Color(0x40000000), Color(0x14000000), Color(0x00000000)]
                  : const [Color(0x8CFFFFFF), Color(0x66FFFFFF), Color(0x40FFFFFF)],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
      ]),
    );
    final base = Opacity(opacity: dark ? 0.95 : 0.85, child: masked);
    if (reduced) return IgnorePointer(child: base);
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            final o = controller.hasClients ? controller.offset : 0.0;
            if (o < 0) {
              return Transform.scale(scale: 1 + (-o / 500), alignment: Alignment.topCenter, child: child);
            }
            final k = (o / 320).clamp(0.0, 1.0);
            if (k >= 1) return const SizedBox.shrink();
            final blur = k * 10;
            return Opacity(
              opacity: 1 - Curves.easeOut.transform(k),
              child: Transform.translate(
                offset: Offset(0, -o * 0.35),
                child: Transform.scale(
                  scale: 1 + k * 0.06,
                  alignment: Alignment.topCenter,
                  child: blur < 0.5 ? child : ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: child),
                ),
              ),
            );
          },
          child: base,
        ),
      ),
    );
  }
}

/// Light surface: translucent over the backdrop with a hairline edge, no heavy fill.
class _SoftSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double radius;
  const _SoftSurface({required this.child, this.padding = const EdgeInsets.all(Gap.md), this.onTap, this.radius = Radii.card});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final box = DecoratedBox(
      decoration: ShapeDecoration(
        // Solid: cards never let the photo show through (readability first).
        color: p.surface,
        shape: continuous(radius, side: BorderSide(color: p.separator)),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return box;
    return Pressable(onTap: onTap, pressedScale: 0.97, child: box);
  }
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
    return _SoftSurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ProgressRing(
            value: FajrTiers.progress(streak),
            size: 72,
            stroke: 6,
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
                  height: 6,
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
    return _SoftSurface(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: Gap.sm, vertical: Gap.sm + 2),
      radius: Radii.tile,
      child: Row(children: [
        Icon(icon, color: p.accentText, size: 22),
        const SizedBox(width: Gap.xs),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(subtitle, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ]),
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
          color: const Color(0xFF0B1218),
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
