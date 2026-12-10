import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai/face_analyzer.dart';
import '../../core/ai/liveness.dart';
import '../../core/api/models.dart';
import '../../design/components.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/visuals.dart';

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

/// Opens the guided scan and resolves with the capture, or null if cancelled.
Future<FaceCapture?> scanFace(
  BuildContext context, {
  required FaceScanMode mode,
  required String title,
  FaceCaptureValidator? validator,
}) {
  return Navigator.of(context).push<FaceCapture>(
    PageRouteBuilder(
      opaque: true,
      transitionDuration: Motion.of(context, const Duration(milliseconds: 380)),
      reverseTransitionDuration: Motion.of(context, const Duration(milliseconds: 240)),
      pageBuilder: (_, __, ___) => FaceScanScreen(mode: mode, title: title, validator: validator),
      transitionsBuilder: (_, a, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Motion.enter),
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(CurvedAnimation(parent: a, curve: Motion.enter)), child: child),
      ),
    ),
  );
}

class FaceScanScreen extends StatefulWidget {
  final FaceScanMode mode;
  final String title;
  final FaceCaptureValidator? validator;

  const FaceScanScreen({super.key, required this.mode, required this.title, this.validator});

  @override
  State<FaceScanScreen> createState() => _FaceScanScreenState();
}

class _FaceScanScreenState extends State<FaceScanScreen> with WidgetsBindingObserver {
  final _analyzer = FaceAnalyzer();
  CameraController? _controller;
  CameraDescription? _camera;
  late LivenessChallenge _challenge;
  Timer? _clock;
  bool _starting = false;
  bool _busy = false;
  bool _finishing = false;
  int _lastFrameMs = 0;
  String? _fatal; // camera unavailable / permission denied
  String? _rejection; // validator message
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _challenge = _newChallenge();
    _start();
  }

  LivenessChallenge _newChallenge() {
    final r = math.Random();
    final turn = r.nextBool() ? LivenessStep.turnLeft : LivenessStep.turnRight;
    final challenge = switch (widget.mode) {
      FaceScanMode.enroll => LivenessChallenge(random: r),
      FaceScanMode.verify => LivenessChallenge(steps: [LivenessStep.center, turn, LivenessStep.blink], timeLimit: const Duration(seconds: 25)),
      FaceScanMode.peer => LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.blink], timeLimit: const Duration(seconds: 25)),
    };
    return challenge..consistencyThreshold = _consistency;
  }

  /// With a learned model the face must stay the same person for the whole challenge.
  double? get _consistency => _analyzer.spec.learned ? _analyzer.spec.consistency : null;

  Future<void> _start() async {
    if (_starting || _controller != null) return;
    _starting = true;
    try {
      await _analyzer.loadModels();
      _challenge.consistencyThreshold = _consistency;
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('NoCamera', 'no camera');
      _camera = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cameras.first);
      if (!mounted) return;
      final controller = CameraController(
        _camera!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Theme.of(context).platform == TargetPlatform.iOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.nv21,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _controller = controller;
      await controller.startImageStream(_onFrame);
      if (!mounted) {
        await _releaseController();
        return;
      }
      _clock?.cancel();
      _clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted) return;
        setState(() => _challenge.tick(const Duration(milliseconds: 100)));
      });
      setState(() {});
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _fatal = e.code.contains('Denied') || e.code.contains('denied')
          ? 'يحتاج التطبيق إذن الكاميرا الأمامية. فعّله من إعدادات الهاتف ثم عد إلى هنا.'
          : 'تعذّر تشغيل الكاميرا على هذا الجهاز.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _fatal = 'تعذّر تشغيل الكاميرا على هذا الجهاز.');
    } finally {
      _starting = false;
    }
  }

  Future<void> _releaseController() async {
    final c = _controller;
    _controller = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) {
        await c.stopImageStream();
      }
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_busy || _finishing || _camera == null || _challenge.phase != LivenessPhase.running) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrameMs < 140) return; // ~7 fps keeps low-end phones cool
    _lastFrameMs = now;
    _busy = true;
    try {
      final orientation = _controller?.value.deviceOrientation ?? DeviceOrientation.portraitUp;
      final obs = await _analyzer.analyze(image, _camera!, orientation, wantDescriptor: _challenge.wantsDescriptor);
      if (!mounted) return;
      final stepChanged = _challenge.onFrame(obs);
      if (stepChanged) HapticFeedback.selectionClick();
      if (_analyzer.consecutiveErrors > 15 && _fatal == null) {
        _fatal = 'تعذّر تحليل صورة الكاميرا على هذا الجهاز.';
      }
      setState(() {});
      if (_challenge.phase == LivenessPhase.success) await _finish();
    } finally {
      _busy = false;
    }
  }

  Future<void> _finish() async {
    _finishing = true;
    final capture = FaceCapture(
      embedding: _challenge.centroid,
      livenessScore: _challenge.livenessScore,
      modelVersion: _analyzer.modelVersion,
    );
    final problem = await widget.validator?.call(capture);
    if (!mounted) return;
    if (problem != null) {
      HapticFeedback.heavyImpact();
      setState(() {
        _rejection = problem;
        _shake++;
        _challenge = _newChallenge();
        _finishing = false;
      });
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {});
    await _controller?.stopImageStream().catchError((_) {});
    await Future.delayed(Motion.of(context, const Duration(milliseconds: 1100)));
    if (mounted) Navigator.of(context).pop(capture);
  }

  void _retry() {
    setState(() {
      _rejection = null;
      _challenge = _newChallenge();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _clock?.cancel();
      unawaited(_releaseController());
    } else if (state == AppLifecycleState.resumed && _controller == null && !_starting && _fatal == null) {
      _challenge = _newChallenge();
      _start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    unawaited(_releaseController());
    _analyzer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final preview = c != null && c.value.isInitialized
        ? FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              // previewSize is landscape; swap for portrait.
              width: c.value.previewSize?.height ?? 480,
              height: c.value.previewSize?.width ?? 640,
              child: CameraPreview(c),
            ),
          )
        : null;
    return FaceScanView(
      title: widget.title,
      challenge: _challenge,
      preview: preview,
      fatal: _fatal,
      rejection: _rejection,
      shake: _shake,
      onRetry: _retry,
      onClose: () => Navigator.of(context).maybePop(),
    );
  }
}

/// Pure presentation of the scan (no camera) — used by the screen and by golden tests.
class FaceScanView extends StatelessWidget {
  final String title;
  final LivenessChallenge challenge;
  final Widget? preview;
  final String? fatal;
  final String? rejection;
  final int shake;
  final VoidCallback onRetry;
  final VoidCallback onClose;

  const FaceScanView({
    super.key,
    required this.title,
    required this.challenge,
    required this.preview,
    required this.onRetry,
    required this.onClose,
    this.fatal,
    this.rejection,
    this.shake = 0,
  });

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF07111C);
    final p = FajrPalette.dark;
    final success = challenge.phase == LivenessPhase.success;
    final timeout = challenge.phase == LivenessPhase.timeout;
    final step = challenge.currentStep;
    final issue = challenge.issue != FaceIssue.none;
    final ringColor = success ? p.success : (issue ? p.warning : p.accent);
    final size = math.min(MediaQuery.sizeOf(context).width - 64, 320.0);

    final instruction = fatal ?? (rejection != null && !success ? rejection! : challenge.instruction);

    return Theme(
      data: Theme.of(context).copyWith(extensions: [p]),
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.screen),
            child: Column(
              children: [
                const SizedBox(height: Gap.xs),
                Row(
                  children: [
                    FajrIconButton(icon: Icons.close_rounded, onPressed: onClose, semanticLabel: 'إغلاق', filled: true),
                    Expanded(
                      child: Text(title, textAlign: TextAlign.center, style: TextStyle(color: p.label, fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(width: 44),
                  ],
                ),
                const SizedBox(height: Gap.md),
                _StepDots(total: challenge.steps.length, done: challenge.completedSteps, color: p.accent, track: p.separator),
                const Spacer(),
                Shake(
                  trigger: shake,
                  child: SizedBox(
                    width: size + 56,
                    height: size + 56,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        _BreathingRing(
                          active: !success && fatal == null && !timeout,
                          child: _SegmentRing(
                            size: size + 36,
                            segments: challenge.steps.length,
                            progress: challenge.progress,
                            color: ringColor,
                            track: Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        ClipOval(
                          child: SizedBox(
                            width: size,
                            height: size,
                            child: ColoredBox(
                              color: const Color(0xFF0F1D2B),
                              child: preview ??
                                  Center(child: Icon(Icons.face_retouching_natural_rounded, size: 96, color: Colors.white.withValues(alpha: 0.35))),
                            ),
                          ),
                        ),
                        if (!success && step != null && fatal == null && !timeout) ...[
                          if (step == LivenessStep.turnLeft || step == LivenessStep.turnRight)
                            _TurnArrows(
                              key: ValueKey(step),
                              towardsLeft: step == LivenessStep.turnLeft,
                              radius: size / 2 + 8,
                              color: p.accent,
                            ),
                          if (step == LivenessStep.blink && !issue) const Positioned(top: 22, child: _BlinkCue()),
                          if (step == LivenessStep.center && !issue)
                            Positioned(bottom: 18, child: _HoldMeter(value: challenge.stepProgress, color: p.accent)),
                        ],
                        if (success)
                          PopIn(
                            child: Container(
                              width: size,
                              height: size,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: p.success.withValues(alpha: 0.82)),
                              child: const Icon(Icons.check_rounded, size: 120, color: Colors.white),
                            ),
                          ),
                        if (success) Positioned.fill(child: ConfettiBurst(play: true, child: const SizedBox.expand())),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: Gap.xl),
                SizedBox(
                  height: 64,
                  child: SwapTransition(
                    child: Text(
                      instruction,
                      key: ValueKey(instruction),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: fatal != null || rejection != null ? p.warning : p.label,
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Gap.xs),
                if (!success && !timeout && fatal == null)
                  Text(
                    'الوقت المتبقي ${math.max(0, challenge.remaining.inSeconds)} ث',
                    style: TextStyle(color: p.secondaryLabel, fontSize: 13, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                const Spacer(),
                if (timeout || fatal != null)
                  FadeSlideIn(
                    child: FajrButton(
                      label: fatal != null ? 'إغلاق' : 'إعادة المحاولة',
                      icon: fatal != null ? Icons.close_rounded : Icons.refresh_rounded,
                      onPressed: fatal != null ? onClose : onRetry,
                    ),
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_rounded, size: 14, color: p.secondaryLabel),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'لا تُحفظ أي صورة — نحفظ بصمة رقمية مشفّرة فقط',
                          style: TextStyle(color: p.secondaryLabel, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: Gap.lg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepDots extends StatelessWidget {
  final int total;
  final int done;
  final Color color;
  final Color track;

  const _StepDots({required this.total, required this.done, required this.color, required this.track});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'الخطوة ${math.min(done + 1, total)} من $total',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(total, (i) {
          final active = i == done;
          return AnimatedContainer(
            duration: Motion.of(context, Motion.medium),
            curve: Motion.enter,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: active ? 28 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i < done || active ? color : track,
              borderRadius: BorderRadius.circular(99),
            ),
          );
        }),
      ),
    );
  }
}

/// Ring split into one arc per challenge step; the active arc fills as the user acts.
class _SegmentRing extends StatelessWidget {
  final double size;
  final int segments;
  final double progress;
  final Color color;
  final Color track;

  const _SegmentRing({required this.size, required this.segments, required this.progress, required this.color, required this.track});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: progress),
      duration: Motion.of(context, const Duration(milliseconds: 280)),
      curve: Motion.move,
      builder: (_, v, __) => TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: Motion.of(context, Motion.medium),
        builder: (_, col, __) => CustomPaint(
          size: Size.square(size),
          painter: _SegmentRingPainter(segments: segments, progress: v, color: col ?? color, track: track),
        ),
      ),
    );
  }
}

class _SegmentRingPainter extends CustomPainter {
  final int segments;
  final double progress;
  final Color color;
  final Color track;

  _SegmentRingPainter({required this.segments, required this.progress, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.0;
    const gap = 0.12; // radians between arcs
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    final seg = 2 * math.pi / segments;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < segments; i++) {
      final start = -math.pi / 2 + i * seg + gap / 2;
      final sweep = seg - gap;
      canvas.drawArc(r, start, sweep, false, paint..color = track);
      final fill = (progress * segments - i).clamp(0.0, 1.0);
      if (fill > 0) canvas.drawArc(r, start, sweep * fill, false, paint..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _SegmentRingPainter old) =>
      old.progress != progress || old.color != color || old.segments != segments;
}

/// Subtle breathing scale while waiting for the user — tells them the camera is live.
class _BreathingRing extends StatefulWidget {
  final Widget child;
  final bool active;
  const _BreathingRing({required this.child, required this.active});

  @override
  State<_BreathingRing> createState() => _BreathingRingState();
}

class _BreathingRingState extends State<_BreathingRing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _BreathingRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.active && !Motion.reduced(context)) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Transform.scale(scale: 1 + 0.025 * Curves.easeInOut.transform(_c.value), child: child),
        child: widget.child,
      );
}

/// Three chevrons sweeping along the ring towards the side the user must turn.
class _TurnArrows extends StatefulWidget {
  final bool towardsLeft;
  final double radius;
  final Color color;
  const _TurnArrows({super.key, required this.towardsLeft, required this.radius, required this.color});

  @override
  State<_TurnArrows> createState() => _TurnArrowsState();
}

class _TurnArrowsState extends State<_TurnArrows> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.towardsLeft ? -1.0 : 1.0;
    return Semantics(
      label: widget.towardsLeft ? 'أدر رأسك نحو اليسار' : 'أدر رأسك نحو اليمين',
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Transform.translate(
          offset: Offset(dir * (widget.radius - 6 + 12 * Curves.easeOut.transform(_c.value)), 0),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                final phase = ((_c.value * 3) - i).clamp(0.0, 1.0);
                final opacity = (math.sin(phase * math.pi)).clamp(0.25, 1.0);
                final icon = Icon(
                  widget.towardsLeft ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                  size: 34,
                  color: widget.color.withValues(alpha: opacity),
                );
                return icon;
              }).reversedIf(!widget.towardsLeft),
            ),
          ),
        ),
      ),
    );
  }
}

extension _ReverseIf<T> on List<T> {
  List<T> reversedIf(bool flip) => flip ? reversed.toList() : this;
}

/// Eye icon that closes and opens to show what a blink looks like.
class _BlinkCue extends StatefulWidget {
  const _BlinkCue();
  @override
  State<_BlinkCue> createState() => _BlinkCueState();
}

class _BlinkCueState extends State<_BlinkCue> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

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
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        // closed between 45% and 60% of the cycle
        final closed = _c.value > 0.45 && _c.value < 0.6;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(99)),
          child: Icon(closed ? Icons.visibility_off_rounded : Icons.visibility_rounded, color: Colors.white, size: 26),
        );
      },
    );
  }
}

class _HoldMeter extends StatelessWidget {
  final double value;
  final Color color;
  const _HoldMeter({required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      height: 8,
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(99)),
      alignment: AlignmentDirectional.centerStart,
      child: AnimatedFractionallySizedBox(
        duration: Motion.of(context, Motion.fast),
        curve: Motion.move,
        widthFactor: value.clamp(0.0, 1.0),
        child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99))),
      ),
    );
  }
}
