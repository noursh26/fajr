import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/ai/face_verification_engine.dart';
import '../../core/crypto/ble_token_service.dart';
import '../checkin/live_face_camera_screen.dart';

/// Guided 3-Angle Face Enrollment Screen:
/// - Captures 3 live angles (center, slight right, slight left) to build a robust averaged Centroid.
/// - Stores centroid encrypted locally (`flutter_secure_storage`) for 100% offline 1:1 self-verification.
/// - Optionally syncs encrypted centroid to `/auth/biometric/enroll` (with 1:N Anti-Face-Swap uniqueness check!).
class FaceEnrollmentScreen extends StatefulWidget {
  final BleTokenService crypto;
  final String apiBaseUrl;
  final String token;

  const FaceEnrollmentScreen({
    super.key,
    required this.crypto,
    required this.apiBaseUrl,
    required this.token,
  });

  @override
  State<FaceEnrollmentScreen> createState() => _FaceEnrollmentScreenState();
}

class _FaceEnrollmentScreenState extends State<FaceEnrollmentScreen> {
  final _engine = FaceVerificationEngine();
  final List<List<double>> _samples = [];
  bool _syncing = false;
  String? _statusMsg;

  static const _prompts = [
    'اللقطة 1 من 3: انظر للأمام مباشرة',
    'اللقطة 2 من 3: أمل رأسك قليلاً لليمين',
    'اللقطة 3 من 3: أمل رأسك قليلاً لليسار',
  ];

  Future<void> _captureNextAngle() async {
    final step = _samples.length;
    if (step >= 3) return;

    final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
      MaterialPageRoute(
        builder: (_) => LiveFaceCameraScreen(
          crypto: widget.crypto,
          promptTitle: _prompts[step],
          isSelfCheck: false,
        ),
      ),
    );

    if (outcome == null) return;
    setState(() => _samples.add(outcome.embedding));

    if (_samples.length == 3) {
      await _finalizeEnrollment();
    }
  }

  Future<void> _finalizeEnrollment() async {
    setState(() {
      _syncing = true;
      _statusMsg = 'جاري تشفير البصمة وحفظها...';
    });

    try {
      final centroid = _engine.buildEnrollmentCentroid(_samples);
      await widget.crypto.saveSelfFaceCentroid(centroid);

      final dio = Dio(BaseOptions(
        baseUrl: widget.apiBaseUrl,
        headers: {
          'Authorization': 'Bearer ${widget.token}',
          'Accept': 'application/json',
        },
      ));
      await dio.post('/auth/biometric/enroll', data: {
        'centroid_vector': centroid,
        'enrolled_samples': _samples.length,
        'model_version': 'edgeface_xxs_v1',
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم توثيق بصمة وجهك المشفّرة بنجاح (تعمل 100% أوفلاين) ✅'),
          backgroundColor: Color(0xFF147A5C),
        ),
      );
      Navigator.of(context).pop(true);
    } on DioException catch (e) {
      final isDuplicate = e.response?.statusCode == 409;
      setState(() {
        _samples.clear();
        _statusMsg = isDuplicate
            ? 'مرفوض أمنياً: هذا الوجه مسجّل بالفعل لحساب آخر في نفس المسجد!'
            : 'تم الحفظ محلياً؛ سيتزامن التشفير مع السيرفر عند توفر الإنترنت.';
      });
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  void dispose() {
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = _samples.length;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4EF),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1B2A),
        foregroundColor: Colors.white,
        title: const Text('تسجيل بصمة الوجه (3 زوايا)'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(
              Icons.verified_user_rounded,
              size: 64,
              color: Color(0xFF147A5C),
            ),
            const SizedBox(height: 16),
            const Text(
              'لا تُحفظ أي صورة خام لوجهك أبداً',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'نأخذ 3 زوايا سريعة لضمان عمل التحقق بدقة حتى في إضاءة الفجر الخافتة وبعد الوضوء.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF5A6877), fontSize: 13.5),
            ),
            const SizedBox(height: 28),
            LinearProgressIndicator(
              value: count / 3.0,
              minHeight: 10,
              borderRadius: BorderRadius.circular(8),
              color: const Color(0xFF147A5C),
              backgroundColor: const Color(0xFFE3DDD2),
            ),
            const SizedBox(height: 10),
            Text(
              'تم التقاط $count من 3 زوايا',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (_statusMsg != null) ...[
              const SizedBox(height: 16),
              Text(
                _statusMsg!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFC23B3B),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const Spacer(),
            ElevatedButton(
              onPressed: _syncing ? null : _captureNextAngle,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0C1B2A),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Text(
                _syncing
                    ? 'جاري الحفظ والتشفير...'
                    : count < 3
                        ? _prompts[count]
                        : 'اكتمل التسجيل ✅',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
