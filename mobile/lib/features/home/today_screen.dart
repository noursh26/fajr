import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app_scope.dart';
import '../../app/checkin_engine.dart';
import '../../core/api/models.dart';
import '../../core/ble/mosque_mesh_service.dart';
import '../../core/location/mosque_fence.dart';
import '../../core/sync/offline_outbox_service.dart';
import '../../core/time/offline_clock_service.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/scene.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';
import '../assist/assist_sheet.dart';
import '../face/face_scan_screen.dart';
import 'check_button.dart';
import 'dawn_dial.dart';

/// What the user is doing right now. The record of today's check-in is kept apart
/// ([TodayCheckinStatus]); this is only the live interaction in the circle.
enum TodayFlow {
  idle,
  bluetooth,
  gps,
  failed,
  face,
  saving,
  qr,
  friendFace,
  friendSaving,
  friendDone,
}

/// "Today": one circle that does everything. Before the Adhan it counts down; while the
/// window is open it holds the check-in button and counts the window; while checking it spins;
/// for the face it becomes the camera and its ring the face ticks; when done it turns green.
/// Nothing scrolls and nothing jumps: the status line and the action row keep their places.
class TodayScreen extends StatefulWidget {
  /// Clock override for tests/goldens.
  final DateTime Function()? now;
  final bool active;
  const TodayScreen({super.key, this.now, this.active = true});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> with WidgetsBindingObserver {
  UserSession? _session;
  TodayFlow _flow = TodayFlow.idle;
  TodayCheckinStatus _record = TodayCheckinStatus.none;
  String? _rejectionReason;
  int _pending = 0;
  PointsSummary? _points;
  List<FajrDayWindow> _schedule = const [];

  /// Until the prayer times are read nothing is open: an empty list must never mean "open".
  bool _scheduleLoaded = false;
  Timer? _ticker;
  bool _celebrate = false;
  bool _refreshing = false;
  String? _currentDay;

  String get _day => _windowState().active?.fajrDate ?? _now.toIso8601String().substring(0, 10);
  bool get _saving => _flow == TodayFlow.saving || _flow == TodayFlow.friendSaving;

  @override
  void didUpdateWidget(TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && !_saving) _resetFlow();
    if (widget.active && !oldWidget.active) _load();
  }


  /// Why the last automatic check (GPS, then nearby devices) failed.
  String? _failReason;
  FaceRingStatus _face = const FaceRingStatus();
  bool _qrMine = false;
  AssistTarget? _friend;
  PeerVerdict? _friendVerdict;
  String? _friendError;

  /// Bumped to restart the face scan widget from scratch.
  int _scanRun = 0;
  int _runId = 0;

  final _elapsed = Stopwatch()..start();
  DateTime? _anchor;
  int _loadId = 0;
  DateTime get _now => widget.now?.call() ?? _anchor?.add(_elapsed.elapsed) ?? DateTime.now();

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

  bool get _recorded =>
      _record == TodayCheckinStatus.savedLocally || _record == TodayCheckinStatus.pendingApproval || _record == TodayCheckinStatus.approved;

  ScenePhase _phase(({FajrDayWindow? active, FajrDayWindow? next}) window) {
    if (_record == TodayCheckinStatus.approved) return ScenePhase.approved;
    if (_record == TodayCheckinStatus.rejected && window.active != null) return ScenePhase.missed;
    if (_recorded) return ScenePhase.awaiting;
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
    context.services.session.addListener(_sessionChanged);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !widget.active) return;
      if (_scheduleLoaded && _currentDay != _day) {
        _currentDay = _day;
        _record = TodayCheckinStatus.none;
        _celebrate = false;
        if (!_saving) _resetFlow();
        _load();
      }
      setState(() {
        // The window closed mid-way: everything that needs it folds away.
        if (!_canCheckIn && _flow != TodayFlow.idle && !_saving) _resetFlow();
      });
    });
  }

  void _sessionChanged() {
    if (mounted && context.services.session.session != null) _load();
  }

  @override
  void deactivate() {
    context.services.session.removeListener(_sessionChanged);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    context.services.session.addListener(_sessionChanged);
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

  void _resetFlow() {
    _runId++;
    _flow = TodayFlow.idle;
    _friend = null;
    _friendVerdict = null;
    _friendError = null;
    _qrMine = false;
  }

  /// [network]: also download a fresh offline pack (schedule, test mode, roster).
  /// Offline this silently falls back to the cached pack.
  Future<void> _load({bool network = false}) async {
    final s = context.services;
    final cached = s.session.session ?? _session;
    if (cached == null) return;
    final load = ++_loadId;
    _session = cached;
    final state = s.checkin.todayCheckinState(cached.userId);
    s.checkin.startAutoSync(_onSyncReport);
    // Always paint from local storage first, including on resume without a network.
    try {
      final results = await Future.wait<Object>([
        state,
        s.checkin.pendingCount(),
        s.backend.cachedSchedule(),
        s.checkin.nowUtcMs(),
      ]);
      if (!mounted || load != _loadId) return;
      final todayState = results[0] as TodayCheckinState;
      setState(() {
        _pending = results[1] as int;
        _schedule = results[2] as List<FajrDayWindow>;
        _anchor = DateTime.fromMillisecondsSinceEpoch(results[3] as int);
        _elapsed..reset()..start();
        _scheduleLoaded = true;
        _currentDay = _day;
        _record = todayState.status;
        _rejectionReason = todayState.rejectionReason;
      });
    } catch (_) {
      if (!mounted || load != _loadId) return;
      setState(() => _scheduleLoaded = true);
    }
    if (network) {
      try {
        final updated = await s.backend.refreshSession(cached);
        if (!mounted || s.session.session?.token != cached.token) return;
        s.session.set(updated);
      } on BackendException catch (error) {
        if (error.status == 401 && s.session.session?.token == cached.token) {
          s.session.set(null);
          await s.backend.logout();
        } else if (error.code == 'APP_UPDATE_REQUIRED' && mounted) {
          showFajrToast(context, error.message, error: true, icon: Icons.system_update_rounded);
        }
      } catch (_) { /* retain the cached schedule while offline */ }
    } else {
      await _refreshPoints();
    }
  }

  Future<void> _refreshPoints() async {
    final s = context.services;
    if (s.session.session == null) return;
    final day = _day;
    final load = _loadId;
    try {
      final pts = await s.backend.fetchMyPoints();
      if (!mounted || load != _loadId || day != _day) return;
      setState(() {
        _points = pts;
        if (pts.attendedToday) {
          _record = TodayCheckinStatus.approved;
          _rejectionReason = null;
        }
      });
    } catch (_) {
      // offline: keep showing the last confirmed streak
    }
  }

  Future<void> _onSyncReport(OutboxSyncReport report) async {
    if (!mounted) return;
    await _refreshPending();
    if (!mounted) return;
    final self = report.selfOutcome;
    final currentWindow = _schedule.where((w) => w.fajrDate == _day).firstOrNull;
    if (self != null && _day == self.fajrDate && (currentWindow == null ||
        (currentWindow.isTest == self.isTest && (self.campaignId == null || currentWindow.campaignId == self.campaignId)))) {
      setState(() {
        if (self.isApproved) {
          _record = TodayCheckinStatus.approved;
          _celebrate = true;
          _rejectionReason = null;
        } else if (self.isRejected) {
          _record = TodayCheckinStatus.rejected;
          _rejectionReason = self.rejectionReason;
        } else {
          _record = TodayCheckinStatus.pendingApproval;
          _rejectionReason = null;
        }
      });
      if (self.isApproved) {
        HapticFeedback.heavyImpact();
        await _refreshPoints();
      }
    }
    if (!mounted) return;
    final rejectedAssist = report.assistedOutcomes.where((a) => a.isRejected).toList();
    if (rejectedAssist.isNotEmpty) {
      showFajrToast(
        context,
        OfflineOutboxService.describeRejectionReason(rejectedAssist.first.reason),
        error: true,
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _refreshPending() async {
    if (!mounted) return;
    try {
      final c = await context.services.checkin.pendingCount();
      if (mounted) setState(() => _pending = c);
    } catch (_) {
      // A badge read error does not invalidate a committed record.
    }
  }

  // ───────────────────────── Self check-in ─────────────────────────

  Future<void> _startCheckin({CapturedBleSighting? qr}) async {
    final s = context.services;
    final session = s.session.session;
    final window = _windowState().active;
    if (!widget.active || session == null || window == null || _recorded) return;
    if (qr == null && _flow != TodayFlow.idle && _flow != TodayFlow.failed) return;
    HapticFeedback.mediumImpact();
    final run = ++_runId;
    setState(() {
      _flow = TodayFlow.gps;
      _failReason = null;
      _record = TodayCheckinStatus.none;
      _rejectionReason = null;
    });
    try {
      if (qr == null) {
        final result = await s.checkin.probe(mosqueId: session.mosqueId, userId: session.userId);
        if (!mounted || run != _runId) return;
        if (result == ProbeOutcome.nearby) setState(() => _flow = TodayFlow.bluetooth);
      }
      await s.checkin.prepareForFace(
        mosqueId: session.mosqueId, userId: session.userId, window: window, qr: qr,
      );
      if (!mounted || run != _runId || s.session.session?.token != session.token) return;
      if (!_canCheckIn || _recorded) {
        setState(_resetFlow);
        return;
      }
      _openSelfFace();
    } catch (error) {
      if (!mounted || run != _runId) return;
      if (qr == null && s.checkin is DeviceCheckinEngine &&
          (error == CheckinFailure.missing || error == CheckinFailure.inaccurate || error == CheckinFailure.expired)) {
        _openQr();
        return;
      }
      HapticFeedback.mediumImpact();
      setState(() {
        _flow = TodayFlow.failed;
        _failReason = error is CheckinFailure ? error.message : 'تعذّر قراءة الموقع. حاول مجددًا.';
      });
    }
  }

  void _openSelfFace() {
    HapticFeedback.lightImpact();
    setState(() {
      _flow = TodayFlow.face;
      _face = const FaceRingStatus(steps: [], text: 'ضع وجهك في الدائرة');
      _scanRun++;
    });
  }

  Future<void> _onSelfFace(FaceCapture capture) async {
    final s = context.services;
    final session = s.session.session ?? _session;
    if (session == null || !mounted || _flow != TodayFlow.face || !_canCheckIn || _recorded) return;
    final run = _runId;
    setState(() => _flow = TodayFlow.saving);
    try {
      await s.checkin.saveSelfCheckin(mosqueId: session.mosqueId, userId: session.userId, liveness: capture.livenessScore);
      if (!mounted || run != _runId) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _flow = TodayFlow.idle;
        if (_record == TodayCheckinStatus.none) _record = TodayCheckinStatus.savedLocally;
      });
      unawaited(_refreshPending());
    } catch (error) {
      if (!mounted || run != _runId) return;
      setState(() {
        _flow = TodayFlow.failed;
        _failReason = error is CheckinFailure ? error.message : 'تعذّر الحفظ على الهاتف. تحقّق من مساحة التخزين.';
      });
    }
  }

  // ───────────────────────── Peer QR ─────────────────────────

  void _openQr() {
    if (!_canCheckIn) return;
    if (!_recorded && _flow == TodayFlow.idle && context.services.checkin is DeviceCheckinEngine) {
      unawaited(_startCheckin());
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _runId++;
      _flow = TodayFlow.qr;
      _qrMine = _recorded;
    });
  }

  void _onQrScanned(CapturedBleSighting sighting) {
    if (!_canCheckIn || _flow != TodayFlow.qr) return;
    if (_recorded) {
      setState(_resetFlow);
      return;
    }
    _startCheckin(qr: sighting);
  }

  // ───────────────────────── Friend ─────────────────────────

  Future<void> _openFriend() async {
    if (!_canCheckIn) return;
    final target = await pickFriend(context);
    if (target == null || !mounted || !widget.active || !_canCheckIn) return;
    HapticFeedback.lightImpact();
    setState(() {
      _runId++;
      _friend = target;
      _friendVerdict = null;
      _friendError = null;
      _flow = TodayFlow.friendFace;
      _face = const FaceRingStatus(steps: [], text: 'وجّه الكاميرا لوجهه');
      _scanRun++;
    });
  }

  Future<String?> _validateFriend(FaceCapture c) async {
    final s = context.services;
    final session = s.session.session ?? _session;
    final target = _friend;
    if (session == null || target == null) return 'تعذّر التحقق';
    final run = _runId;
    final v = await s.checkin.verifyPeerFace(target: target, capture: c, recorderId: session.userId, asSupervisor: session.isSupervisor);
    if (!mounted || run != _runId || _flow != TodayFlow.friendFace) return 'توقّف التحقق';
    _friendVerdict = v;
    if (v.isBlocked && mounted) setState(() => _friendError = v.message);
    return v.isBlocked ? v.message : null;
  }

  Future<void> _onFriendFace(FaceCapture capture) async {
    final s = context.services;
    final session = s.session.session ?? _session;
    final target = _friend;
    final verdict = _friendVerdict;
    if (session == null || target == null || verdict == null || verdict.isBlocked || !mounted || !_canCheckIn || _flow != TodayFlow.friendFace) return;
    final run = _runId;
    setState(() => _flow = TodayFlow.friendSaving);
    try {
      await s.checkin.saveAssisted(
        mosqueId: session.mosqueId,
        recorderId: session.userId,
        asSupervisor: session.isSupervisor,
        target: target,
        face: capture,
      );
      HapticFeedback.heavyImpact();
      await _refreshPending();
      if (!mounted || run != _runId) return;
      setState(() => _flow = TodayFlow.friendDone);
      await Future.delayed(Motion.of(context, const Duration(milliseconds: 2600)) + const Duration(milliseconds: 400));
      if (mounted && run == _runId && _flow == TodayFlow.friendDone) setState(_resetFlow);
    } catch (error) {
      if (!mounted || run != _runId) return;
      setState(() {
        _flow = TodayFlow.friendFace;
        _scanRun++;
        _friendError = error is CheckinFailure ? error.message : 'تعذّر الحفظ على الهاتف — أعد المسح';
      });
    }
  }

  // ───────────────────────── Layout ─────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    final p = FajrPalette.of(context);
    final live = context.services.session.session;
    if (live != null) _session = live;
    final session = live ?? _session;
    if (session == null) return const SizedBox.shrink();

    final window = _windowState();
    final phase = _phase(window);
    final media = MediaQuery.of(context);
    final textScale = media.textScaler.scale(1).clamp(1.0, 1.35);

    return Stack(children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: math.min(media.size.width * 16 / 9, media.size.height * 0.9),
        child: RepaintBoundary(child: _Backdrop(phase: phase, image: _sceneImage(phase))),
      ),
      Positioned.fill(
        child: LayoutBuilder(builder: (context, c) {
          final headerH = 48.0 * textScale;
          final statusH = 64.0 * textScale;
          final actionsH = 52.0 * textScale;
          // Inside the shell the floating tab bar is already in the bottom padding (extendBody).
          final tabBar = math.max(media.padding.bottom + Gap.sm, Gap.lg);
          final top = media.padding.top;
          // Keep the tap targets at full size. Short landscape windows can scroll.
          final above = top + headerH + Gap.md;
          final footer = tabBar + actionsH + statusH + Gap.lg + Gap.sm;
          final height = math.max(c.maxHeight, above + 196 + footer);
          final dial = math.min(math.min(c.maxWidth - Gap.md * 2, 460.0), height - above - footer);
          final mid = (height / 2).clamp(above + dial / 2, height - footer - dial / 2 + 0.001);
          final below = mid + dial / 2;
          return SingleChildScrollView(child: SizedBox(height: height, child: Stack(children: [
            Positioned(top: top, left: 0, right: 0, height: headerH, child: _header(p, session, window)),
            Positioned(
              top: mid - dial / 2,
              left: 0,
              right: 0,
              height: dial,
              child: Center(
                child: ConfettiBurst(play: _celebrate, child: _dial(p, window, dial)),
              ),
            ),
            Positioned(
              top: below + Gap.lg,
              left: 0,
              right: 0,
              bottom: tabBar,
              child: Column(children: [
                SizedBox(height: statusH, child: _statusLine(p, window)),
                const Spacer(),
                SizedBox(height: actionsH, child: _actions(p)),
              ]),
            ),
          ])));
        }),
      ),
    ]);
  }

  Widget _header(FajrPalette p, UserSession session, ({FajrDayWindow? active, FajrDayWindow? next}) window) {
    final t = Theme.of(context).textTheme;
    final streak = _points?.currentStreak ?? session.currentStreak;
    final isTest = window.active?.isTest ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
      child: Row(children: [
        _Chip(
          icon: Icons.local_fire_department_rounded,
          color: p.accentText,
          semantics: 'سلسلتك $streak يوم',
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedNumber(value: streak, style: t.titleMedium?.copyWith(color: p.accentText, height: 1.1)),
            const SizedBox(width: 3),
            Text('يوم', style: t.labelMedium?.copyWith(color: p.accentText.withValues(alpha: 0.8))),
          ]),
        ),
        const SizedBox(width: Gap.xs),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              child: isTest
                  ? _Chip(
                      key: const ValueKey('test'),
                      icon: Icons.science_rounded,
                      color: const Color(0xFF9B7BFF),
                      child: Text('وضع تجريبي', style: t.labelMedium?.copyWith(color: p.label)),
                    )
                  : _pending > 0
                      ? _Chip(
                          key: const ValueKey('pending'),
                          icon: Icons.cloud_upload_rounded,
                          color: p.warning,
                          child: Text('$_pending بانتظار المزامنة',
                              style: t.labelMedium?.copyWith(color: p.label), maxLines: 1, overflow: TextOverflow.ellipsis),
                        )
                      : _Chip(
                          key: const ValueKey('mosque'),
                          icon: Icons.mosque_rounded,
                          color: p.accentText,
                          child: Text(session.mosqueName, style: t.labelMedium?.copyWith(color: p.label),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
            ),
          ),
        ),
      ]),
    );
  }

  // ───────────────────────── The circle ─────────────────────────

  Widget _dial(FajrPalette p, ({FajrDayWindow? active, FajrDayWindow? next}) window, double size) {
    final active = window.active;
    final open = _canCheckIn;
    final testColor = const Color(0xFF9B7BFF);
    final windowColor = (active?.isTest ?? false) ? testColor : p.accent;
    final ms = _now.millisecondsSinceEpoch;

    double windowLeft() => active == null ? 0 : (active.windowClosesUtcMs - ms) / math.max(1, active.windowClosesUtcMs - active.adhanUtcMs);

    late DialRing ring;
    late Color color;
    var value = 0.0;
    FaceRingStatus? face;
    late Widget child;
    late String key;

    if (!open) {
      final next = window.next;
      ring = DialRing.timer;
      color = p.accent;
      value = next == null ? 0 : ((next.adhanUtcMs - ms) / const Duration(hours: 24).inMilliseconds).clamp(0.0, 1.0);
      child = _ClosedFace(next: next, now: _now, loaded: _scheduleLoaded, hasSchedule: _schedule.isNotEmpty);
      key = 'closed';
    } else {
      switch (_flow) {
        case TodayFlow.idle || TodayFlow.bluetooth || TodayFlow.gps || TodayFlow.failed:
          if (_flow == TodayFlow.idle && _recorded) {
            ring = DialRing.full;
            color = _record == TodayCheckinStatus.approved ? p.success : p.accent;
            child = _DoneFace(status: _record);
            key = 'done-${_record.name}';
          } else if (_flow == TodayFlow.idle && _record == TodayCheckinStatus.rejected) {
            ring = DialRing.full;
            color = p.danger;
            child = _OpenFace(
                window: active!, now: _now, color: windowColor, busy: false, glyph: CheckGlyph.retry, onTap: _startCheckin, size: size);
            key = 'open';
          } else {
            final busy = _flow == TodayFlow.bluetooth || _flow == TodayFlow.gps;
            ring = busy ? DialRing.spinning : DialRing.timer;
            color = _flow == TodayFlow.failed ? p.danger : windowColor;
            value = windowLeft();
            child = _OpenFace(
              window: active!,
              now: _now,
              color: windowColor,
              busy: busy,
              size: size,
              glyph: switch (_flow) {
                TodayFlow.bluetooth => CheckGlyph.bluetooth,
                TodayFlow.gps => CheckGlyph.gps,
                TodayFlow.failed => CheckGlyph.retry,
                _ => CheckGlyph.start,
              },
              onTap: _startCheckin,
            );
            key = 'open';
          }
        case TodayFlow.face || TodayFlow.friendFace:
          ring = DialRing.face;
          color = _face.problem ? p.warning : p.success;
          face = _face;
          final run = _runId;
          final friend = _flow == TodayFlow.friendFace;
          child = context.services.faceRing(
            context,
            FaceRingRequest(
              mode: friend ? FaceScanMode.peer : FaceScanMode.verify,
              validator: friend ? _validateFriend : context.services.checkin.validateOwnFace,
              onCaptured: friend ? _onFriendFace : _onSelfFace,
              onStatus: (st) {
                if (mounted && run == _runId && st != _face) setState(() => _face = st);
              },
            ),
          );
          key = 'face-$_scanRun';
        case TodayFlow.saving || TodayFlow.friendSaving:
          ring = DialRing.spinning;
          color = p.success;
          child = const _SealingFace();
          key = 'saving';
        case TodayFlow.qr:
          ring = DialRing.full;
          color = windowColor;
          child = context.services.peerQrRing(
            context,
            session: (context.services.session.session ?? _session)!,
            showMine: _qrMine,
            onScanned: _onQrScanned,
          );
          key = 'qr';
        case TodayFlow.friendDone:
          final verified = _friendVerdict?.kind == PeerVerdictKind.verified;
          ring = DialRing.full;
          color = verified ? p.success : p.warning;
          child = _FriendDoneFace(verified: verified);
          key = 'friend-done';
      }
    }

    return Semantics(
      container: true,
      child: DawnDial(
        size: size,
        ring: ring,
        value: value,
        color: color,
        face: face,
        glass: true,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          switchInCurve: Motion.enter,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(a), child: c),
          ),
          child: KeyedSubtree(key: ValueKey(key), child: child),
        ),
      ),
    );
  }

  // ───────────────────────── Under the circle ─────────────────────────

  Widget _statusLine(FajrPalette p, ({FajrDayWindow? active, FajrDayWindow? next}) window) {
    final t = Theme.of(context).textTheme;
    String? title;
    String? sub;
    // Words on this screen are amber; only success and refusal keep their own colours.
    var color = p.accentText;
    final open = _canCheckIn;

    String recordTitle() => switch (_record) {
          TodayCheckinStatus.approved => 'تم اعتماد حضورك!',
          TodayCheckinStatus.pendingApproval => 'بانتظار مزامنة الأجهزة',
          TodayCheckinStatus.savedLocally => 'حُفظ حضورك على الهاتف',
          TodayCheckinStatus.rejected => 'لم يُعتمد التسجيل',
          TodayCheckinStatus.none => '',
        };
    String? recordSub() => switch (_record) {
          TodayCheckinStatus.approved => 'تقبّل الله طاعتك',
          TodayCheckinStatus.pendingApproval => 'يُعتمد تلقائيًا عند اكتمال أدلة القرب',
          TodayCheckinStatus.savedLocally => 'سنرسله تلقائيًا عند عودة الاتصال',
          TodayCheckinStatus.rejected => OfflineOutboxService.describeRejectionReason(_rejectionReason),
          TodayCheckinStatus.none => null,
        };

    if (!open) {
      if (_record != TodayCheckinStatus.none) {
        title = recordTitle();
        sub = recordSub();
        color = _record == TodayCheckinStatus.rejected ? p.danger : (_record == TodayCheckinStatus.approved ? p.success : p.accentText);
      } else if (!_scheduleLoaded) {
        sub = 'نقرأ مواقيت الصلاة…';
      } else if (window.next == null) {
        title = 'التسجيل غير متاح الآن';
        sub = 'افتح التطبيق متصلاً بالإنترنت مرة لتنزيل المواقيت';
      }
    } else {
      switch (_flow) {
        case TodayFlow.idle:
          if (_record != TodayCheckinStatus.none) {
            title = recordTitle();
            sub = recordSub();
            color = _record == TodayCheckinStatus.rejected ? p.danger : (_record == TodayCheckinStatus.approved ? p.success : p.accentText);
          } else {
            sub = 'يعمل بدون إنترنت داخل المسجد';
          }
        case TodayFlow.bluetooth:
          title = 'تحقق عبر البلوتوث';
        case TodayFlow.gps:
          title = 'تحقق عبر GPS';
        case TodayFlow.failed:
          title = 'تعذّر التحقق';
          sub = _failReason;
          color = p.danger;
        case TodayFlow.face:
          title = _face.text;
          color = _face.problem ? p.warning : p.accentText;
        case TodayFlow.saving || TodayFlow.friendSaving:
          title = 'نحفظ حضورك على الهاتف…';
        case TodayFlow.qr:
          title = _qrMine ? 'دع صديقك يمسح رمزك' : 'وجّه الكاميرا لرمز صديقك';
        case TodayFlow.friendFace:
          title = _friendError ?? _face.text;
          sub = _friend?.name;
          color = _friendError != null ? p.danger : (_face.problem ? p.warning : p.accentText);
        case TodayFlow.friendDone:
          final verified = _friendVerdict?.kind == PeerVerdictKind.verified;
          title = verified ? 'تم التحقق من وجه ${_friend?.name ?? ''}' : 'حُفظ تسجيل الطالب';
          sub = 'يُرسل للتحقق عند المزامنة';
          color = verified ? p.success : p.accentText;
      }
    }

    final k = '$title|$sub';
    return Semantics(
      liveRegion: true,
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.medium),
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a), child: c),
        ),
        child: Padding(
          key: ValueKey(k),
          padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
          child: LayoutBuilder(
            builder: (context, box) => FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: box.maxWidth,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (title != null && title.isNotEmpty)
                    Text(title,
                        style: t.headlineSmall?.copyWith(color: color, height: 1.3),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  if (title != null && title.isNotEmpty && sub != null && sub.isNotEmpty) const SizedBox(height: Gap.xxs),
                  if (sub != null && sub.isNotEmpty)
                    Text(sub,
                        style: t.bodyMedium?.copyWith(color: p.label, height: 1.45),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _updatePack() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await _load(network: true);
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      if (_flow == TodayFlow.failed) _resetFlow();
    });
    if (!_canCheckIn && _windowState().next == null) {
      showFajrToast(context, 'تعذّر تحديث المواقيت. تحقّق من الاتصال وأعد المحاولة.', error: true);
    }
  }

  Widget _actions(FajrPalette p) {
    final Widget row;
    if ((_scheduleLoaded && !_canCheckIn && _windowState().next == null) ||
        (_flow == TodayFlow.failed && _failReason == CheckinFailure.missingMosque.message)) {
      row = Center(key: const ValueKey('refresh'), child: FajrButton(
        label: 'تحديث بيانات المسجد', icon: Icons.refresh_rounded, compact: true, expand: false,
        loading: _refreshing, onPressed: _refreshing ? null : _updatePack,
      ));
    } else if (!_canCheckIn) {
      row = const SizedBox.shrink(key: ValueKey('none'));
    } else {
      switch (_flow) {
        case TodayFlow.idle || TodayFlow.failed:
          row = Row(key: const ValueKey('main'), children: [
            Expanded(child: _ActionPill(icon: Icons.qr_code_2_rounded, label: 'رمز QR', onTap: _openQr)),
            const SizedBox(width: Gap.sm),
            Expanded(child: _ActionPill(icon: Icons.volunteer_activism_rounded, label: 'سجّل لصديق', onTap: _openFriend)),
          ]);
        case TodayFlow.qr:
          row = Row(key: const ValueKey('qr'), children: [
            Expanded(
              child: FajrSegmented<bool>(
                segments: const [(false, 'امسح رمز صديق'), (true, 'اعرض رمزي')],
                value: _qrMine,
                onChanged: (v) => setState(() => _qrMine = v),
              ),
            ),
            const SizedBox(width: Gap.xs),
            FajrIconButton(icon: Icons.close_rounded, semanticLabel: 'إغلاق', onPressed: () => setState(_resetFlow)),
          ]);
        case TodayFlow.bluetooth || TodayFlow.gps || TodayFlow.face || TodayFlow.friendFace:
          row = Center(
            key: const ValueKey('cancel'),
            child: _ActionPill(icon: Icons.close_rounded, label: 'إلغاء', onTap: () => setState(_resetFlow), compact: true),
          );
        default:
          row = const SizedBox.shrink(key: ValueKey('busy'));
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.medium),
        transitionBuilder: (c, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(a), child: c),
        ),
        child: row,
      ),
    );
  }
}

// ───────────────────────── Faces of the circle ─────────────────────────

String _two(int v) => v.toString().padLeft(2, '0');
String _fmt(Duration d) => d.inHours > 0
    ? '${_two(d.inHours)}:${_two(d.inMinutes % 60)}:${_two(d.inSeconds % 60)}'
    : '${_two(d.inMinutes)}:${_two(d.inSeconds % 60)}';
String _clock(int utcMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(utcMs);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// Before the Adhan: when it opens, how long until then, and how long the Iqamah is after it.
class _ClosedFace extends StatelessWidget {
  final FajrDayWindow? next;
  final DateTime now;
  final bool loaded;
  final bool hasSchedule;
  const _ClosedFace({required this.next, required this.now, required this.loaded, required this.hasSchedule});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    final n = next;
    final digits = n == null ? '--:--' : _fmt(Duration(milliseconds: math.max(0, n.adhanUtcMs - now.millisecondsSinceEpoch)));
    final iqamah = n == null ? null : ((n.iqamahUtcMs - n.adhanUtcMs) / 60000).round();
    final amber = p.accentText;
    return LayoutBuilder(builder: (context, c) {
      // The countdown is the subject: large, amber, and on the exact centre of the circle
      // (which is the centre of the screen). The lines around it are spaced evenly.
      final w = c.maxWidth;
      final digitSize = w * (digits.length > 5 ? 0.2 : 0.27);
      return Semantics(
        label: n == null ? 'مواعيد الفجر غير متوفرة' : 'يفتح التسجيل بعد $digits، الساعة ${_clock(n.adhanUtcMs)}',
        child: ExcludeSemantics(
          child: Stack(alignment: Alignment.center, children: [
            Align(
              alignment: const Alignment(0, -0.5),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(n == null ? 'مواعيد الفجر' : 'يُفتح التسجيل بعد',
                    style: t.titleMedium?.copyWith(color: amber.withValues(alpha: 0.85), fontSize: w * 0.06)),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: RollingDigits(
                text: digits,
                style: TextStyle(
                    fontFamily: 'NotoSansArabic',
                    fontSize: digitSize,
                    height: 1.0,
                    fontWeight: FontWeight.w700,
                    color: amber,
                    letterSpacing: -0.5,
                    fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            Align(
              alignment: const Alignment(0, 0.58),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (n != null) ...[
                    _Meta(icon: Icons.wb_twilight_rounded, text: 'يفتح الساعة ${_clock(n.adhanUtcMs)}', size: w * 0.052),
                    SizedBox(height: w * 0.025),
                    if (iqamah != null && iqamah > 0)
                      _Meta(icon: Icons.groups_rounded, text: 'الإقامة بعد $iqamah دقيقة', size: w * 0.052),
                  ] else if (loaded && !hasSchedule)
                    Text('تظهر بعد أول مزامنة', style: t.bodyMedium?.copyWith(color: amber))
                  else if (loaded)
                    Text('نلتقي فجر الغد بإذن الله', style: t.bodyMedium?.copyWith(color: amber)),
                ]),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;
  final double size;
  const _Meta({required this.icon, required this.text, this.size = 15});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: size * 1.15, color: p.accentText),
      SizedBox(width: size * 0.4),
      Text(text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(color: p.accentText.withValues(alpha: 0.9), fontSize: size)),
    ]);
  }
}

/// The window is open: the time left (small, in the brand colour, on top), the big round
/// check-in button in the middle, and the Iqamah time under it.
class _OpenFace extends StatelessWidget {
  final FajrDayWindow window;
  final DateTime now;
  final Color color;
  final bool busy;
  final CheckGlyph glyph;
  final VoidCallback onTap;
  final double size;

  const _OpenFace({
    required this.window,
    required this.now,
    required this.color,
    required this.busy,
    required this.glyph,
    required this.onTap,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final left = Duration(milliseconds: math.max(0, window.windowClosesUtcMs - now.millisecondsSinceEpoch));
    final digits = _fmt(left);
    final ink = window.isTest ? color : p.accentText;
    return LayoutBuilder(builder: (context, c) {
      final inner = c.maxWidth;
      return Column(children: [
        SizedBox(
          height: inner * 0.27,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Semantics(
              label: 'ينتهي التسجيل بعد $digits',
              child: ExcludeSemantics(
                child: AnimatedScale(
                  // While the phone checks, the clock steps back: the button is what matters.
                  scale: busy ? 0.78 : 1,
                  duration: Motion.of(context, Motion.slow),
                  curve: Motion.enter,
                  child: AnimatedOpacity(
                    opacity: busy ? 0.6 : 1,
                    duration: Motion.of(context, Motion.slow),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Padding(
                        padding: EdgeInsets.only(top: inner * 0.04),
                        child: RollingDigits(
                          text: digits,
                          style: TextStyle(
                              fontFamily: 'NotoSansArabic',
                              fontSize: inner * 0.13,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: ink,
                              fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                      Text(window.isTest ? 'وقت التجربة المتبقي' : 'الوقت المتبقي للتسجيل',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: ink.withValues(alpha: 0.8))),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(child: Center(child: CheckButton(size: inner * 0.46, glyph: glyph, onTap: onTap))),
        SizedBox(
          height: inner * 0.17,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _Meta(icon: Icons.groups_rounded, text: 'الإقامة ${_clock(window.iqamahUtcMs)}', size: inner * 0.05),
          ),
        ),
      ]);
    });
  }
}

class _DoneFace extends StatelessWidget {
  final TodayCheckinStatus status;
  const _DoneFace({required this.status});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final (icon, label, tint) = switch (status) {
      TodayCheckinStatus.approved => (Icons.verified_rounded, 'تم اعتماد الحضور', p.success),
      TodayCheckinStatus.pendingApproval => (Icons.hourglass_top_rounded, 'بانتظار الاعتماد', p.accentText),
      _ => (Icons.mobile_friendly_rounded, 'محفوظ على الهاتف', p.accentText),
    };
    return Semantics(
      label: label,
      child: PopIn(
        child: DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: p.surface.withValues(alpha: 0.86)),
          child: LayoutBuilder(builder: (context, c) => Center(
            child: Icon(icon, size: c.maxWidth * 0.38, color: tint),
          )),
        ),
      ),
    );
  }
}

class _FriendDoneFace extends StatelessWidget {
  final bool verified;
  const _FriendDoneFace({required this.verified});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return PopIn(
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: (verified ? p.success : p.warning).withValues(alpha: 0.9)),
        child: LayoutBuilder(
          builder: (context, c) => Center(
            child: Icon(verified ? Icons.how_to_reg_rounded : Icons.hourglass_top_rounded, size: c.maxWidth * 0.38, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _SealingFace extends StatelessWidget {
  const _SealingFace();

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return LayoutBuilder(
      builder: (context, c) => Center(
        child: Icon(Icons.lock_rounded, size: c.maxWidth * 0.26, color: p.success),
      ),
    );
  }
}

// ───────────────────────── Small parts ─────────────────────────

class _Chip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Widget child;
  final String? semantics;
  const _Chip({super.key, required this.icon, required this.color, required this.child, this.semantics});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Semantics(
      label: semantics,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: ShapeDecoration(color: p.surface.withValues(alpha: 0.92), shape: StadiumBorder(side: BorderSide(color: p.separator))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Flexible(child: child),
        ]),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool compact;
  const _ActionPill({required this.icon, required this.label, required this.onTap, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final t = Theme.of(context).textTheme;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.96,
      semanticLabel: label,
      child: Container(
        height: 52,
        padding: EdgeInsets.symmetric(horizontal: compact ? Gap.lg : Gap.sm),
        decoration: ShapeDecoration(color: p.surface, shape: StadiumBorder(side: BorderSide(color: p.separator))),
        child: Row(mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max, mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 22, color: p.accentText),
          const SizedBox(width: 8),
          Flexible(child: Text(label, style: t.titleSmall?.copyWith(color: p.accentText), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }
}

/// Time digits where only the digit that changes rolls up, like a system clock.
class RollingDigits extends StatelessWidget {
  final String text;
  final TextStyle style;
  const RollingDigits({super.key, required this.text, required this.style});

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

/// The day's photograph as a quiet, fixed backdrop: dissolved at the bottom so it never fights
/// the circle, greyed when the check-in was refused.
class _Backdrop extends StatelessWidget {
  final ScenePhase phase;
  final String image;
  const _Backdrop({required this.phase, required this.image});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final missed = phase == ScenePhase.missed;
    final photo = AnimatedSwitcher(
      duration: Motion.of(context, const Duration(milliseconds: 900)),
      layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]),
      child: ColorFiltered(
        key: ValueKey('$image-$missed'),
        colorFilter: missed
            ? const ColorFilter.matrix([0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0, 0, 0, 1, 0])
            : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
        child: Image.asset(image,
            fit: BoxFit.cover, alignment: Alignment.bottomCenter, gaplessPlayback: true, filterQuality: FilterQuality.medium),
      ),
    );
    return IgnorePointer(
      child: Opacity(
        opacity: dark ? 0.9 : 0.8,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white, Colors.white, Colors.transparent],
            stops: [0.0, 0.7, 1.0],
          ).createShader(r),
          child: Stack(fit: StackFit.expand, children: [
            photo,
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: dark
                      ? const [Color(0x66000000), Color(0x40000000), Color(0x26000000)]
                      : const [Color(0x66FFFFFF), Color(0x40FFFFFF), Color(0x59FFFFFF)],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
