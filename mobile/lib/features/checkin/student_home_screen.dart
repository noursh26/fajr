import 'package:flutter/material.dart';

import '../../core/ble/mosque_mesh_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/sync/offline_outbox_service.dart';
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

/// Ultra-Simple One-Button Student Fajr Check-In Screen:
/// - ZERO technical jargon visible (no RSSI, HMAC, EigenTrust, or UUID shown to the student!).
/// - Silent progressive fallback behind the scenes:
///   1. Auto GPS Door Pre-Lock + Bluetooth Nearby Mesh Sweep (3-4s)
///   2. Friendly 2-second live face circle ("انظر للكاميرا ثانية واحدة 😊")
///   3. Only if 0 nearby BLE devices found -> offers 1-tap "امسح QR من صديق أو مشرف بجانبك"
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

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  _CheckinStage _stage = _CheckinStage.idle;
  int _pendingSyncCount = 0;
  DoorGpsLock? _gpsLock;
  List<CapturedBleSighting> _sightings = const [];
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _refreshPendingCount();
    widget.outbox.startInstantConnectivitySync(
      onSynced: (count) {
        _refreshPendingCount();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تمت مزامنة $count تسجيل تلقائياً بنجاح ✅'),
            backgroundColor: const Color(0xFF147A5C),
          ),
        );
      },
    );
  }

  Future<void> _refreshPendingCount() async {
    final cnt = await widget.outbox.pendingOutboxCount();
    if (mounted) setState(() => _pendingSyncCount = cnt);
  }

  /// Main one-button check-in flow with silent progressive fallback.
  Future<void> _startOneTapCheckin() async {
    setState(() {
      _stage = _CheckinStage.scanningNearby;
      _statusMessage = 'جاري التأكد من وجودك في المسجد...';
    });

    final btReady = await widget.mesh.ensureBluetoothEnabled();
    if (!btReady) {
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
        // Discovered nearby verified device(s) -> jump straight to 2-second Face Check ONLY!
        setState(() {
          _stage = _CheckinStage.faceQuickCheck;
          _statusMessage = 'انظر للكاميرا ثانية واحدة 😊';
        });
      } else {
        // Silent progressive fallback -> 1-tap Peer/Supervisor QR scan!
        setState(() {
          _stage = _CheckinStage.qrFallback;
          _statusMessage = 'امسح رمز QR من أي صديق أو مشرف بجانبك';
        });
      }
    } catch (_) {
      setState(() {
        _stage = _CheckinStage.qrFallback;
        _statusMessage = 'يمكنك إكمال التسجيل بمسح QR من صديق بجانبك';
      });
    }
  }

  /// Completes check-in after on-device face liveness & 1:1 check passes (100% offline!).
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

    await _refreshPendingCount();
    setState(() {
      _stage = _CheckinStage.savedOffline;
      _statusMessage = 'تقبّل الله! تم حفظ حضورك وسيتزامن تلقائياً فور توفر الإنترنت 🌙';
    });
  }

  void _openAssistElementarySheet() {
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
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4EF),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Clean Calm Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'أهلاً يا ${widget.studentName}',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF122130),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.mosqueName,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF5A6877),
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6EBD4),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Text(
                      '🔥 ${widget.currentStreak} أيام',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF9C6615),
                      ),
                    ),
                  ),
                ],
              ),

              const Spacer(),

              // Center Action Area — Zero clutter!
              _buildCenterActionCard(),

              const Spacer(),

              // Secondary simple button for elementary kids / phoneless friends
              OutlinedButton.icon(
                onPressed: _openAssistElementarySheet,
                icon: const Icon(Icons.group_add_rounded),
                label: const Text(
                  'سجّل صديقاً معي (بلا هاتف)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0C1B2A),
                  side: const BorderSide(color: Color(0xFFD7D0C4)),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
              ),

              if (_pendingSyncCount > 0) ...[
                const SizedBox(height: 12),
                Text(
                  'لديك $_pendingSyncCount تسجيل بانتظار توفر الإنترنت للمزامنة التلقائية',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF5A6877),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCenterActionCard() {
    switch (_stage) {
      case _CheckinStage.idle:
        return Column(
          children: [
            const Text(
              'نافذة الفجر مفتوحة الآن (30 دقيقة بعد الأذان)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF147A5C), fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 24),
            GestureDetector(
              onTap: _startOneTapCheckin,
              child: Container(
                width: 220,
                height: 220,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0C1B2A),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0C1B2A).withValues(alpha: 0.24),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.mosque_rounded, size: 52, color: Color(0xFFC68627)),
                    SizedBox(height: 12),
                    Text(
                      'سجّل حضوري الآن',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );

      case _CheckinStage.bluetoothPrompt:
        return _SimpleCard(
          icon: Icons.bluetooth_rounded,
          color: const Color(0xFF0C1B2A),
          title: 'تفعيل البلوتوث',
          subtitle: _statusMessage ?? '',
          actionLabel: 'شغّل البلوتوث وأكمل',
          onAction: _startOneTapCheckin,
        );

      case _CheckinStage.scanningNearby:
        return const Column(
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: CircularProgressIndicator(
                strokeWidth: 5,
                color: Color(0xFF147A5C),
              ),
            ),
            SizedBox(height: 20),
            Text(
              'لحظة واحدة... نتأكد من وجودك في المسجد',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ],
        );

      case _CheckinStage.faceQuickCheck:
        return _SimpleCard(
          icon: Icons.face_retouching_natural_rounded,
          color: const Color(0xFF147A5C),
          title: 'انظر للكاميرا ثانية واحدة 😊',
          subtitle: 'تم اكتشاف المسجد تلقائياً — تبقى التحقق السريع من وجهك فقط.',
          actionLabel: 'فتح الكاميرا وتأكيد الوجه',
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
        return _SimpleCard(
          icon: Icons.qr_code_scanner_rounded,
          color: const Color(0xFFC68627),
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
              setState(() {
                _sightings = [..._sightings, scanned];
                _stage = _CheckinStage.faceQuickCheck;
              });
            }
          },
        );

      case _CheckinStage.savedOffline:
        return _SimpleCard(
          icon: Icons.check_circle_rounded,
          color: const Color(0xFF147A5C),
          title: 'تم تسجيل حضورك بنجاح!',
          subtitle: _statusMessage ?? '',
          actionLabel: 'العودة للشاشة الرئيسية',
          onAction: () => setState(() => _stage = _CheckinStage.idle),
        );
    }
  }
}

class _SimpleCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _SimpleCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE3DDD2)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 54, color: color),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFF5A6877)),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onAction,
              style: ElevatedButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
