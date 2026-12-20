import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/ai/face_analyzer.dart';
import '../../core/ai/liveness.dart';
import '../../core/api/models.dart';
import '../../core/platform/screen_security_service.dart';

enum FaceScanMode {
  /// Full challenge (centre, both turns, blink) — used to register a face.
  enroll,

  /// Centre, one turn, blink — used to confirm it is the account owner.
  verify,

  /// Centre and blink — scanning a friend/child during assisted check-in.
  peer,
}

/// Returns null when the capture is accepted, or an Arabic message explaining why not
/// (the scan then restarts in place).
typedef FaceCaptureValidator = Future<String?> Function(FaceCapture capture);

/// The camera, the on-device analyser and the liveness challenge of one face scan. Shared by
/// the full-screen scan (registration) and the scan inside the Today circle, so both run the
/// exact same checks. Listeners are notified on every frame that changes what is shown.
class FaceCaptureSession extends ChangeNotifier {
  final FaceScanMode mode;
  final FaceCaptureValidator? validator;

  /// Called once with an accepted capture.
  final void Function(FaceCapture capture) onCaptured;

  FaceCaptureSession({required this.mode, required this.onCaptured, this.validator}) {
    challenge = _newChallenge();
    unawaited(ScreenSecurityService.enableScreenshotProtection());
  }

  final _analyzer = FaceAnalyzer();
  CameraController? controller;
  CameraDescription? _camera;
  late LivenessChallenge challenge;
  Timer? _clock;
  bool _starting = false;
  bool _busy = false;
  bool _finishing = false;
  bool _disposed = false;
  int _lastFrameMs = 0;

  /// Camera unavailable / permission denied.
  String? fatal;

  /// Last validator message (the face did not match).
  String? rejection;

  /// Bumped on every rejection so the view can shake.
  int shake = 0;

  bool get done => challenge.phase == LivenessPhase.success && _finishing;

  LivenessChallenge _newChallenge() {
    final r = math.Random();
    final turn = r.nextBool() ? LivenessStep.turnLeft : LivenessStep.turnRight;
    final c = switch (mode) {
      FaceScanMode.enroll => LivenessChallenge(random: r),
      FaceScanMode.verify => LivenessChallenge(steps: [LivenessStep.center, turn, LivenessStep.blink], timeLimit: const Duration(seconds: 25)),
      FaceScanMode.peer => LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.blink], timeLimit: const Duration(seconds: 25)),
    };
    return c..consistencyThreshold = _consistency;
  }

  /// With a learned model the face must stay the same person for the whole challenge.
  double? get _consistency => _analyzer.spec.learned ? _analyzer.spec.consistency : null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start({required bool iosFormat}) async {
    if (_starting || controller != null || _disposed) return;
    _starting = true;
    try {
      await _analyzer.loadModels();
      challenge.consistencyThreshold = _consistency;
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('NoCamera', 'no camera');
      _camera = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cameras.first);
      if (_disposed) return;
      final c = CameraController(
        _camera!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: iosFormat ? ImageFormatGroup.bgra8888 : ImageFormatGroup.nv21,
      );
      await c.initialize();
      if (_disposed) {
        await c.dispose();
        return;
      }
      controller = c;
      await c.startImageStream(_onFrame);
      if (_disposed) {
        await _release();
        return;
      }
      _clock?.cancel();
      _clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
        challenge.tick(const Duration(milliseconds: 100));
        _notify();
      });
      _notify();
    } on CameraException catch (e) {
      fatal = e.code.contains('Denied') || e.code.contains('denied')
          ? 'اسمح بالكاميرا من الإعدادات'
          : 'تعذّر تشغيل الكاميرا';
      _notify();
    } catch (_) {
      fatal = 'تعذّر تشغيل الكاميرا';
      _notify();
    } finally {
      _starting = false;
    }
  }

  Future<void> _release() async {
    final c = controller;
    controller = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_busy || _finishing || _camera == null || challenge.phase != LivenessPhase.running) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrameMs < 140) return; // ~7 fps keeps low-end phones cool
    _lastFrameMs = now;
    _busy = true;
    try {
      final orientation = controller?.value.deviceOrientation ?? DeviceOrientation.portraitUp;
      final obs = await _analyzer.analyze(image, _camera!, orientation, wantDescriptor: challenge.wantsDescriptor);
      if (_disposed) return;
      if (challenge.onFrame(obs)) HapticFeedback.selectionClick();
      if (_analyzer.consecutiveErrors > 15 && fatal == null) fatal = 'تعذّر تحليل الكاميرا';
      _notify();
      if (challenge.phase == LivenessPhase.success) await _finish();
    } finally {
      _busy = false;
    }
  }

  Future<void> _finish() async {
    _finishing = true;
    final capture = FaceCapture(
      embedding: challenge.centroid,
      livenessScore: challenge.livenessScore,
      modelVersion: _analyzer.modelVersion,
    );
    final problem = await validator?.call(capture);
    if (_disposed) return;
    if (problem != null) {
      HapticFeedback.heavyImpact();
      rejection = problem;
      shake++;
      challenge = _newChallenge();
      _finishing = false;
      _notify();
      return;
    }
    HapticFeedback.mediumImpact();
    _notify();
    await controller?.stopImageStream().catchError((_) {});
    onCaptured(capture);
  }

  void retry() {
    rejection = null;
    challenge = _newChallenge();
    _notify();
  }

  /// App went to the background: the camera must be released.
  void pause() {
    _clock?.cancel();
    unawaited(_release());
  }

  void resume({required bool iosFormat}) {
    if (controller == null && !_starting && fatal == null) {
      challenge = _newChallenge();
      start(iosFormat: iosFormat);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(ScreenSecurityService.disableScreenshotProtection());
    _clock?.cancel();
    unawaited(_release());
    _analyzer.dispose();
    super.dispose();
  }
}

/// Camera preview filling its box (cover), portrait-corrected.
Widget? faceCameraPreview(CameraController? c) {
  if (c == null || !c.value.isInitialized) return null;
  return FittedBox(
    fit: BoxFit.cover,
    child: SizedBox(
      // previewSize is landscape; swap for portrait.
      width: c.value.previewSize?.height ?? 480,
      height: c.value.previewSize?.width ?? 640,
      child: CameraPreview(c),
    ),
  );
}
