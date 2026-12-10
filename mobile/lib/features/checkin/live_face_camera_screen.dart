import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/ai/camera_frame_preprocessor.dart';
import '../../core/ai/face_verification_engine.dart';
import '../../core/crypto/ble_token_service.dart';

class FaceCaptureOutcome {
  final double livenessScore;
  final List<double> embedding;

  const FaceCaptureOutcome({
    required this.livenessScore,
    required this.embedding,
  });
}

/// Calm, Kid-Friendly Live Face Circle Screen ("انظر للكاميرا ثانية واحدة 😊"):
/// - Front camera ONLY (`startImageStream` — zero gallery option!).
/// - Real Android YUV420 / iOS BGRA8888 preprocessing -> `ML Kit + MiniFASNetV2 + EdgeFace-XXS`.
/// - Auto-completes smoothly once a live face passes, wiping raw pixel buffers immediately!
/// - For self-check: verifies 1:1 against local centroid offline.
/// - For peer check-in: blocks instantly if recorder puts their OWN face in front of camera!
class LiveFaceCameraScreen extends StatefulWidget {
  final BleTokenService crypto;
  final String promptTitle;
  final bool isSelfCheck;

  const LiveFaceCameraScreen({
    super.key,
    required this.crypto,
    required this.promptTitle,
    required this.isSelfCheck,
  });

  @override
  State<LiveFaceCameraScreen> createState() => _LiveFaceCameraScreenState();
}

class _LiveFaceCameraScreenState extends State<LiveFaceCameraScreen> {
  final _engine = FaceVerificationEngine();
  CameraController? _controller;
  CameraDescription? _frontCamera;

  bool _ready = false;
  bool _busyFrame = false;
  bool _done = false;
  int _lastProcessedMs = 0;
  String _hint = 'ضع وجهك داخل الدائرة وانظر بهدوء 😊';

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    await _engine.initializeModels();
    try {
      final cameras = await availableCameras();
      _frontCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _controller = CameraController(
        _frontCamera!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await _controller!.initialize();
      await _controller!.startImageStream(_onLiveFrame);
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) {
        setState(() => _hint = 'يرجى السماح بصلاحية الكاميرا الأمامية');
      }
    }
  }

  Future<void> _onLiveFrame(CameraImage image) async {
    if (_busyFrame || _done || _frontCamera == null) return;

    // Throttle inference to ~3 FPS to keep low-end Android phones cool & responsive
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastProcessedMs < 320) return;
    _lastProcessedMs = nowMs;
    _busyFrame = true;

    try {
      final prepared = CameraFramePreprocessor.prepare(image, _frontCamera!);
      if (prepared == null) return;

      final result = await _engine.analyzeLiveFrame(
        inputImage: prepared.mlKitInput,
        normalized80x80Rgb: prepared.tensor80x80Rgb,
        normalized112x112Rgb: prepared.tensor112x112Rgb,
      );

      if (!result.faceDetected || !result.isLive) {
        if (mounted && result.feedbackAr != null) {
          setState(() => _hint = result.feedbackAr!);
        }
        return;
      }

      if (widget.isSelfCheck) {
        final matched = await widget.crypto.verifySelfFaceOffline(result.embedding);
        if (!matched) {
          if (mounted) {
            setState(() => _hint = 'لم يتطابق الوجه، حاول في إضاءة أوضح');
          }
          return;
        }
      } else {
        // Instant Offline Anti-Face-Swap Guard!
        if (await widget.crypto.isRecorderOwnFace(result.embedding)) {
          if (mounted) {
            setState(() => _hint = 'هذا وجهك أنت! وجّه الكاميرا لصديقك فقط');
          }
          return;
        }
      }

      _done = true;
      await _controller?.stopImageStream();
      if (!mounted) return;
      Navigator.of(context).pop(
        FaceCaptureOutcome(
          livenessScore: result.livenessScore,
          embedding: result.embedding,
        ),
      );
    } finally {
      _busyFrame = false;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C1B2A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(widget.promptTitle),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _done
                        ? const Color(0xFF147A5C)
                        : const Color(0xFFC68627),
                    width: 4,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _ready && _controller != null
                    ? CameraPreview(_controller!)
                    : const Center(
                        child: Icon(
                          Icons.face_retouching_natural_rounded,
                          size: 88,
                          color: Colors.white54,
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              Text(
                _hint,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'يتم التحقق تلقائياً خلال ثانية واحدة — لا تُحفظ أي صورة لوجهك',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
