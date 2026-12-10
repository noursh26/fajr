import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ble/mosque_mesh_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/sync/offline_outbox_service.dart';
import '../../core/theme/fajr_brand_theme.dart';
import '../../core/time/offline_clock_service.dart';
import '../assist/assist_child_sheet.dart';
import 'live_face_camera_screen.dart';
import 'peer_qr_scanner_screen.dart';

enum _CheckinStage {
  idle,
  bluetoothPrompt,
  scanningNearby,
  faceQuickCheck,
  qrFallback,
  savedOffline,
}

/// Brand-Kit Motivating Student Fajr Home Screen (`examples/phone.png` + real dawn sanctuary art):
/// - Ultra-simple 1-button check-in ("سجّل حضور الفجر") — zero technical jargon visible.
/// - Apple-Fitness-inspired Dawn Commitment Ring + 5 uplifting Fajr Identity Tiers (zero shaming!).
/// - Tactile haptic feedback + one-shot DawnCelebrationBurst upon check-in completion.
class StudentHomeScreen extends StatefulWidget {
  final BleTokenService crypto;
  final OfflineClockService clock;
  final MosqueMeshService mesh;
  final OfflineOutboxService outbox;
  final int mosqueId;
  final String mosqueName;
  final int userId;
  final String studentName;
  final bool isSupervisor;
  final int currentStreak;

  const StudentHomeScreen({
    super.key,
    required this.crypto,
    required this.clock,
    required this.mesh,
    required this.outbox,
    required this.mosqueId,
    required this.mosqueName,
    required this.userId,
    required this.studentName,
    required this.isSupervisor,
    required this.currentStreak,
  });

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen>
    with SingleTickerProviderStateMixin {
  _CheckinStage _stage = _CheckinStage.idle;
  int _pendingSyncCount = 0;
  bool _checkedInToday = false;
  DoorGpsLock? _gpsLock;
  List<CapturedBleSighting> _sightings = const [];
  String? _statusMessage;

  late final AnimationController _radarCtrl;

  @override
  void initState() {
    super.initState();
    _radarCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    _refreshPendingCount();
    widget.outbox.startInstantConnectivitySync(
      onSynced: (count) {
        _refreshPendingCount();
        if (!mounted) return;
        HapticFeedback.mediumImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تمت مزامنة $count تسجيل تلقائياً بنجاح'),
            backgroundColor: FajrColors.present,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _radarCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshPendingCount() async {
    final cnt = await widget.outbox.pendingOutboxCount();
    if (mounted) setState(() => _pendingSyncCount = cnt);
  }

  Future<void> _startOneTapCheckin() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _stage = _CheckinStage.scanningNearby;
      _statusMessage = 'لحظة واحدة... نتأكد من وجودك في المسجد';
    });

    final btReady = await widget.mesh.ensureBluetoothEnabled();
    if (!btReady) {
      HapticFeedback.vibrate();
      setState(() {
        _stage = _CheckinStage.bluetoothPrompt;
        _statusMessage = 'فعّل البلوتوث ليتم تسجيل حضورك تلقائياً خلال ثوانٍ.';
      });
      return;
    }

    try {
      final nowMs = await widget.clock.currentMonotonicUtcMs();
      final results = await Future.wait([
        widget.clock.captureDoorGpsPreLock(),
        widget.mesh.runMutualMeshSweep(
          mosqueId: widget.mosqueId,
          userId: widget.userId,
          currentUtcMs: nowMs,
        ),
      ]);

      _gpsLock = results[0] as DoorGpsLock;
      _sightings = results[1] as List<CapturedBleSighting>;

      if (_sightings.isNotEmpty) {
        HapticFeedback.lightImpact();
        setState(() {
          _stage = _CheckinStage.faceQuickCheck;
          _statusMessage = 'تم اكتشاف المسجد — انظر للكاميرا ثانية واحدة فقط.';
        });
      } else {
        setState(() {
          _stage = _CheckinStage.qrFallback;
          _statusMessage = 'امسح رمز QR من أي صديق أو مشرف بجانبك في المسجد.';
        });
      }
    } catch (_) {
      setState(() {
        _stage = _CheckinStage.qrFallback;
        _statusMessage = 'يمكنك إكمال التسجيل بمسح QR من صديق أو مشرف بجانبك.';
      });
    }
  }

  Future<void> _completeAfterFaceVerified({
    required double livenessScore,
    String method = 'ble_mesh',
  }) async {
    final nowMs = await widget.clock.currentMonotonicUtcMs();
    final gps = _gpsLock;
    final dayKey = DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true)
        .toIso8601String()
        .substring(0, 10);

    await widget.outbox.enqueueOutboxPayload(
      idempotencyKey: 'self_${widget.userId}_$dayKey',
      payload: {
        'mosque_id': widget.mosqueId,
        'self_checkin': {
          'idempotency_key': 'self_${widget.userId}_$dayKey',
          'primary_method': method,
          'gps_lat': gps?.latitude ?? 0.0,
          'gps_lng': gps?.longitude ?? 0.0,
          'gps_utc_ms': gps?.gpsSatelliteUtcMs ?? nowMs,
          'monotonic_utc_ms': gps?.monotonicUtcMs ?? nowMs,
          'is_mock_location': gps?.isMockLocation ?? false,
          'self_face_liveness_score': livenessScore,
        },
        'ble_sightings': _sightings.map((s) => s.toJson()).toList(),
      },
    );

    // Tactile celebratory double-pulse
    HapticFeedback.heavyImpact();
    Future<void>.delayed(const Duration(milliseconds: 95), () {
      HapticFeedback.mediumImpact();
    });

    await _refreshPendingCount();
    setState(() {
      _checkedInToday = true;
      _stage = _CheckinStage.savedOffline;
      _statusMessage =
          'تقبّل الله! سُجّل حضورك لهذا الفجر وسيتزامن تلقائياً فور توفر الإنترنت.';
    });
  }

  void _openAssistElementarySheet() {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AssistChildSheet(
        mosqueId: widget.mosqueId,
        recorderId: widget.userId,
        isSupervisor: widget.isSupervisor,
        crypto: widget.crypto,
        clock: widget.clock,
        outbox: widget.outbox,
        onSaved: _refreshPendingCount,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStreak =
        _checkedInToday ? widget.currentStreak + 1 : widget.currentStreak;
    final tier = FajrMotivation.tierForDays(effectiveStreak);
    final tierProgress = FajrMotivation.progressInTier(effectiveStreak);
    final weeklyFilled = (effectiveStreak % 7 == 0 && effectiveStreak > 0)
        ? 7
        : (effectiveStreak % 7);

    return Scaffold(
      backgroundColor: FajrColors.night,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Real Bespoke Islamic Dawn Sanctuary Backdrop
          Image.asset(
            'assets/brand/mobile-fajr-sanctuary.jpg',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(color: FajrColors.night),
          ),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  FajrColors.night.withValues(alpha: 0.92),
                  FajrColors.night.withValues(alpha: 0.78),
                  FajrColors.night.withValues(alpha: 0.95),
                ],
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Brand Bar (exact examples/phone.png style)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Image.asset(
                        'assets/brand/lockup-light.png',
                        height: 34,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Text(
                          'رجال الفجر',
                          style: TextStyle(
                            fontFamily: 'NotoKufiArabic',
                            fontSize: 18,
                            color: FajrColors.ivory,
                          ),
                        ),
                      ),
                      FajrStatusPill(
                        label: _checkedInToday
                            ? 'تم التسجيل'
                            : _pendingSyncCount > 0
                                ? 'قيد المراجعة'
                                : 'حملة المسجد',
                        backgroundColor: _checkedInToday
                            ? FajrColors.present
                            : _pendingSyncCount > 0
                                ? FajrColors.pending
                                : FajrColors.present,
                        icon: _checkedInToday
                            ? Icons.check_circle_rounded
                            : Icons.mosque_rounded,
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  // Warm Dawn Greeting
                  Text(
                    'صباح الخير، يا ${widget.studentName}',
                    style: const TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      fontSize: 25,
                      fontWeight: FontWeight.w700,
                      color: FajrColors.ivory,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${widget.mosqueName} · نافذة الفجر (30 دقيقة بعد الأذان)',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: FajrColors.mutedOnDark,
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Panel 1: Primary Dawn Check-In Action Card (Slate #263D4A, 24px radius)
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: _buildPrimaryPanel(),
                  ),

                  const SizedBox(height: 16),

                  // Panel 2: Dawn Commitment Ring + Ethical Tier Progress (Zero-Shaming!)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: FajrColors.slate.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: FajrColors.ivory.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FajrStatusPill(
                                label: 'مرتبة ${tier.titleAr}',
                                backgroundColor: FajrColors.amber,
                                icon: Icons.auto_awesome_rounded,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                effectiveStreak == 0
                                    ? 'ابدأ أول فجر لك اليوم'
                                    : '$effectiveStreak أيام حضور موثّق',
                                style: const TextStyle(
                                  fontFamily: 'NotoKufiArabic',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: FajrColors.ivory,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                tier.encouragementAr,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: FajrColors.mutedOnDark,
                                  height: 1.5,
                                ),
                              ),
                              const SizedBox(height: 12),
                              // 7-Day Weekly Momentum Strip
                              Row(
                                children: List.generate(7, (idx) {
                                  final filled = idx < weeklyFilled;
                                  return Expanded(
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 280),
                                      height: 7,
                                      margin: EdgeInsets.only(left: idx == 6 ? 0 : 5),
                                      decoration: BoxDecoration(
                                        color: filled
                                            ? FajrColors.present
                                            : FajrColors.ivory.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(50),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        DawnCommitmentRing(
                          progress: tierProgress,
                          size: 88,
                          centerLabel: '$effectiveStreak',
                          centerSublabel: tier.nextTargetDays != null
                              ? 'من ${tier.nextTargetDays}'
                              : 'حارس الفجر',
                          completedToday: _checkedInToday,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Panel 3: Companion Assist for Elementary Kids / Phoneless Friends (+2 Helper Bonus!)
                  FajrPressScale(
                    onTap: _openAssistElementarySheet,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: FajrColors.slate.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: FajrColors.amber.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: FajrColors.night,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.group_add_rounded,
                              color: FajrColors.amber,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'سجّل صديقاً معي (بلا هاتف)',
                                  style: TextStyle(
                                    fontFamily: 'NotoKufiArabic',
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: FajrColors.ivory,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'لطلاب الابتدائي والأصدقاء · مكافأة +2 نقاط رفيق',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: FajrColors.mutedOnDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_left_rounded,
                            color: FajrColors.amber,
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (_pendingSyncCount > 0) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: FajrColors.night.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: FajrColors.amber.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.cloud_upload_outlined,
                            size: 18,
                            color: FajrColors.amber,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'لديك $_pendingSyncCount تسجيل محفوظ أوفلاين وسيتزامن فور توفر الإنترنت.',
                              style: const TextStyle(
                                fontSize: 12,
                                color: FajrColors.ivory,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryPanel() {
    switch (_stage) {
      case _CheckinStage.idle:
        return Container(
          key: const ValueKey('idle'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: FajrColors.slate.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: FajrColors.ivory.withValues(alpha: 0.10),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'حضور اليوم',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: FajrColors.amber,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'جاهز لتسجيل حضورك؟',
                style: TextStyle(
                  fontFamily: 'NotoKufiArabic',
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: FajrColors.ivory,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'بضغطة واحدة فقط — وإن تعذّر التسجيل تواصل مع مشرف المسجد.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: FajrColors.mutedOnDark,
                ),
              ),
              const SizedBox(height: 18),
              FajrPressScale(
                heavyHaptic: true,
                onTap: _startOneTapCheckin,
                child: Container(
                  height: 56,
                  decoration: BoxDecoration(
                    color: FajrColors.amber,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: FajrColors.amber.withValues(alpha: 0.25),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.mosque_rounded, color: FajrColors.night, size: 22),
                      SizedBox(width: 10),
                      Text(
                        'سجّل حضور الفجر',
                        style: TextStyle(
                          fontFamily: 'NotoSansArabic',
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: FajrColors.night,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

      case _CheckinStage.scanningNearby:
        return Container(
          key: const ValueKey('scanning'),
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
          decoration: BoxDecoration(
            color: FajrColors.slate.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              SizedBox(
                width: 96,
                height: 96,
                child: AnimatedBuilder(
                  animation: _radarCtrl,
                  builder: (_, __) {
                    final v = _radarCtrl.value;
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 46 + (v * 50),
                          height: 46 + (v * 50),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: FajrColors.amber.withValues(alpha: 1 - v),
                              width: 2.5,
                            ),
                          ),
                        ),
                        Container(
                          width: 54,
                          height: 54,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: FajrColors.night,
                          ),
                          child: const Icon(
                            Icons.bluetooth_searching_rounded,
                            color: FajrColors.amber,
                            size: 28,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'نتأكد من وجودك في المسجد...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'NotoKufiArabic',
                  fontSize: 17,
                  color: FajrColors.ivory,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'يعمل بالكامل دون إنترنت خلال ثوانٍ.',
                style: TextStyle(fontSize: 13, color: FajrColors.mutedOnDark),
              ),
            ],
          ),
        );

      case _CheckinStage.bluetoothPrompt:
        return _StagePanel(
          key: const ValueKey('bt'),
          pillLabel: 'بحاجة لإجراء',
          pillColor: FajrColors.actionNeeded,
          icon: Icons.bluetooth_rounded,
          title: 'تفعيل البلوتوث',
          subtitle: _statusMessage ?? '',
          actionLabel: 'شغّل البلوتوث وأكمل',
          onAction: _startOneTapCheckin,
        );

      case _CheckinStage.faceQuickCheck:
        return _StagePanel(
          key: const ValueKey('face'),
          pillLabel: 'الخطوة الأخيرة',
          pillColor: FajrColors.present,
          icon: Icons.face_retouching_natural_rounded,
          title: 'انظر للكاميرا ثانية واحدة',
          subtitle:
              'تم التحقق من وجودك في المسجد — تبقى لمسة التأكيد السريعة فقط (دون حفظ أي صورة).',
          actionLabel: 'فتح الكاميرا وإتمام التسجيل',
          onAction: () async {
            final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
              MaterialPageRoute(
                builder: (_) => LiveFaceCameraScreen(
                  crypto: widget.crypto,
                  promptTitle: 'تأكيد الوجه السريع',
                  isSelfCheck: true,
                ),
              ),
            );
            if (outcome != null) {
              await _completeAfterFaceVerified(
                livenessScore: outcome.livenessScore,
                method: _sightings.isNotEmpty ? 'ble_mesh' : 'peer_qr',
              );
            }
          },
        );

      case _CheckinStage.qrFallback:
        return _StagePanel(
          key: const ValueKey('qr'),
          pillLabel: 'خيار بديل فوري',
          pillColor: FajrColors.pending,
          icon: Icons.qr_code_scanner_rounded,
          title: 'امسح رمز QR من صديق أو مشرف',
          subtitle: _statusMessage ?? '',
          actionLabel: 'فتح ماسح رمز QR',
          onAction: () async {
            final scanned = await Navigator.of(context).push<CapturedBleSighting>(
              MaterialPageRoute(
                builder: (_) => PeerQrScannerScreen(
                  crypto: widget.crypto,
                  clock: widget.clock,
                  mosqueId: widget.mosqueId,
                  userId: widget.userId,
                ),
              ),
            );
            if (scanned != null && mounted) {
              HapticFeedback.lightImpact();
              setState(() {
                _sightings = [..._sightings, scanned];
                _stage = _CheckinStage.faceQuickCheck;
              });
            }
          },
        );

      case _CheckinStage.savedOffline:
        return DawnCelebrationBurst(
          key: const ValueKey('saved'),
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: FajrColors.slate.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: FajrColors.present.withValues(alpha: 0.45),
                width: 1.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(
                  child: FajrStatusPill(
                    label: 'تم التسجيل · +15 نقطة متوقعة',
                    backgroundColor: FajrColors.present,
                    icon: Icons.check_circle_rounded,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'تقبّل الله طاعتك!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'NotoKufiArabic',
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: FajrColors.ivory,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _statusMessage ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: FajrColors.mutedOnDark,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 18),
                FajrPressScale(
                  onTap: () => setState(() => _stage = _CheckinStage.idle),
                  child: Container(
                    height: 50,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: FajrColors.night,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'العودة للرئيسية',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: FajrColors.amber,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }
}

class _StagePanel extends StatelessWidget {
  final String pillLabel;
  final Color pillColor;
  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _StagePanel({
    super.key,
    required this.pillLabel,
    required this.pillColor,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: FajrColors.slate.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: FajrColors.ivory.withValues(alpha: 0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FajrStatusPill(
              label: pillLabel,
              backgroundColor: pillColor,
              icon: icon,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              fontFamily: 'NotoKufiArabic',
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: FajrColors.ivory,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 13.5,
              color: FajrColors.mutedOnDark,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 18),
          FajrPressScale(
            heavyHaptic: true,
            onTap: onAction,
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: FajrColors.amber,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: FajrColors.night,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
