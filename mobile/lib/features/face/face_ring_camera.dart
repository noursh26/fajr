import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/ai/liveness.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../home/dawn_dial.dart';
import 'face_capture_session.dart';

/// The face scan inside the Today circle: the front camera clipped to the circle, nothing
/// else. The ring around it (drawn by the Today screen) shows progress; the line under the
/// circle shows the two-word instruction. Same checks as the full-screen scan.
class FaceRingCamera extends StatefulWidget {
  final FaceRingRequest request;
  const FaceRingCamera({super.key, required this.request});

  @override
  State<FaceRingCamera> createState() => _FaceRingCameraState();
}

class _FaceRingCameraState extends State<FaceRingCamera> with WidgetsBindingObserver {
  late final FaceCaptureSession _session = FaceCaptureSession(
    mode: widget.request.mode,
    validator: widget.request.validator,
    onCaptured: widget.request.onCaptured,
  )..addListener(_changed);

  FaceRingStatus? _last;
  bool _ios = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ios = Theme.of(context).platform == TargetPlatform.iOS;
      _session.start(iosFormat: _ios);
    });
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final c = _session.challenge;
    final fresh = c.completedSteps == 0 && c.stepProgress == 0;
    final override = _session.fatal ?? (fresh ? _session.rejection : null);
    final status = FaceRingStatus.of(c, override: override);
    if (status != _last) {
      _last = status;
      widget.request.onStatus(status);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _session.pause();
    } else if (state == AppLifecycleState.resumed) {
      _session.resume(iosFormat: _ios);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final c = _session.challenge;
    final success = c.phase == LivenessPhase.success;
    final timeout = c.phase == LivenessPhase.timeout;
    final preview = faceCameraPreview(_session.controller);
    return Shake(
      trigger: _session.shake,
      child: ClipOval(
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(
            color: const Color(0xFF0F1D2B),
            child: preview ?? Center(child: Icon(Icons.face_rounded, size: 72, color: Colors.white.withValues(alpha: 0.3))),
          ),
          if (success)
            PopIn(
              child: ColoredBox(
                color: p.success.withValues(alpha: 0.78),
                child: const Center(child: Icon(Icons.check_rounded, size: 96, color: Colors.white)),
              ),
            ),
          if (timeout || _session.fatal != null)
            Material(
              color: Colors.black.withValues(alpha: 0.55),
              child: InkWell(
                onTap: _session.fatal == null ? _session.retry : null,
                child: Center(
                  child: Icon(_session.fatal == null ? Icons.refresh_rounded : Icons.no_photography_rounded, size: 56, color: Colors.white),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
