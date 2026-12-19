import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../core/ai/liveness.dart';
import '../../design/tokens.dart';

/// What the outer ring of the Today circle is doing. One ring, five jobs: it is the same
/// stroke that counts down, spins while the phone checks, turns into the face-scan ticks and
/// fills green when the check-in is done — it is never swapped for another widget.
enum DialRing {
  /// Empties as time runs out (to the Adhan, or to the end of the 30-minute window).
  timer,

  /// Indeterminate: the phone is checking (Bluetooth / GPS / signing).
  spinning,

  /// Radial ticks around the camera; each side lights up as the head turns that way.
  face,

  /// Full ring, one colour (done, or refused).
  full,
}

/// How far the face scan has come, as the ring needs it: which side belongs to which step.
@immutable
class FaceRingStatus {
  final List<LivenessStep> steps;
  final int completed;
  final double stepProgress;
  final bool success;

  /// The camera sees a problem (too far, two faces…): the ticks turn amber.
  final bool problem;

  /// Two or three words for the line under the circle.
  final String text;

  const FaceRingStatus({
    this.steps = const [LivenessStep.center, LivenessStep.blink],
    this.completed = 0,
    this.stepProgress = 0,
    this.success = false,
    this.problem = false,
    this.text = 'ضع وجهك في الدائرة',
  });

  factory FaceRingStatus.of(LivenessChallenge c, {String? override}) => FaceRingStatus(
        steps: c.steps,
        completed: c.completedSteps,
        stepProgress: c.stepProgress,
        success: c.phase == LivenessPhase.success,
        problem: c.issue != FaceIssue.none && c.phase == LivenessPhase.running,
        text: override ?? c.shortInstruction,
      );

  @override
  bool operator ==(Object other) =>
      other is FaceRingStatus &&
      other.completed == completed &&
      (other.stepProgress - stepProgress).abs() < 0.01 &&
      other.success == success &&
      other.problem == problem &&
      other.text == text &&
      other.steps.length == steps.length;

  @override
  int get hashCode => Object.hash(completed, (stepProgress * 100).round(), success, problem, text, steps.length);
}

/// The Today circle: a ring (see [DialRing]) around whatever the moment needs in its middle.
class DawnDial extends StatefulWidget {
  final double size;
  final DialRing ring;

  /// For [DialRing.timer]: 1 = full ring, 0 = empty.
  final double value;
  final Color color;
  final FaceRingStatus? face;
  final Widget child;

  /// Frosts the photo behind the middle of the dial so the text on it stays legible.
  final bool glass;

  const DawnDial({
    super.key,
    required this.size,
    required this.ring,
    required this.color,
    required this.child,
    this.value = 0,
    this.face,
    this.glass = false,
  });

  /// Stroke width, shared with the camera inset so the camera sits just inside the ring.
  static double strokeOf(double size) => size * 0.042;

  /// Space between the edge of the dial and its content (the camera / the middle).
  static double insetOf(double size) => size * 0.085;

  @override
  State<DawnDial> createState() => _DawnDialState();
}

class _DawnDialState extends State<DawnDial> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpin();
  }

  @override
  void didUpdateWidget(covariant DawnDial old) {
    super.didUpdateWidget(old);
    _syncSpin();
  }

  void _syncSpin() {
    final want = widget.ring == DialRing.spinning && !Motion.reduced(context);
    if (want && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!want && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final ring = widget.ring;
    final slow = Motion.of(context, const Duration(milliseconds: 350));
    final reduced = Motion.reduced(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dial = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: widget.color),
      duration: Motion.of(context, Motion.slow),
      builder: (context, color, child) => TweenAnimationBuilder<double>(
        // 0 = continuous arc, 1 = ticks.
        tween: Tween(end: ring == DialRing.face ? 1 : 0),
        duration: slow,
        curve: Motion.enter,
        builder: (context, ticks, child) => TweenAnimationBuilder<double>(
          // The ring folds into the star (and unfolds back) slowly enough to be seen.
          tween: Tween(end: ring == DialRing.spinning ? 1 : 0),
          duration: Motion.of(context, const Duration(milliseconds: 420)),
          builder: (context, spinning, child) => TweenAnimationBuilder<double>(
            // Draws itself in on first show, then follows the clock smoothly.
            tween: Tween(
                begin: 0,
                end: switch (ring) { DialRing.full => 1.0, DialRing.face => 1.0, _ => widget.value.clamp(0.0, 1.0) }),
            duration: Motion.of(context, const Duration(milliseconds: 520)),
            curve: Motion.move,
            builder: (context, value, child) => AnimatedBuilder(
              animation: _spin,
              builder: (context, child) => CustomPaint(
                painter: _DialPainter(
                  value: value,
                  color: color ?? widget.color,
                  track: p.label.withValues(alpha: 0.08),
                  ticks: ticks,
                  spinning: spinning,
                  spinPhase: reduced ? 0.15 : _spin.value,
                  face: widget.face,
                  tickIdle: p.label.withValues(alpha: 0.16),
                  problem: p.warning,
                ),
                child: child,
              ),
              child: child,
            ),
            child: child,
          ),
          child: child,
        ),
        child: child,
      ),
      child: Padding(
        padding: EdgeInsets.all(DawnDial.insetOf(widget.size)),
        child: widget.child,
      ),
    );
    return SizedBox.square(
      dimension: widget.size,
      child: !widget.glass
          ? dial
          : Stack(fit: StackFit.expand, children: [
              // A frosted disc just inside the ring, like the material under iOS controls.
              Padding(
                padding: EdgeInsets.all(DawnDial.strokeOf(widget.size) * 1.1),
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                    child: ColoredBox(color: p.background.withValues(alpha: dark ? 0.76 : 0.84)),
                  ),
                ),
              ),
              dial,
            ]),
    );
  }
}

class _DialPainter extends CustomPainter {
  final double value;
  final Color color;
  final Color track;
  final double ticks;
  final double spinning;
  final double spinPhase;
  final FaceRingStatus? face;
  final Color tickIdle;
  final Color problem;

  _DialPainter({
    required this.value,
    required this.color,
    required this.track,
    required this.ticks,
    required this.spinning,
    required this.spinPhase,
    required this.face,
    required this.tickIdle,
    required this.problem,
  });

  static const _tickCount = 72;

  /// Each liveness step owns one side of the ring: hold still = chin (bottom), blink = top,
  /// and a turn lights the side the head turns to.
  static double _sideOf(LivenessStep s) => switch (s) {
        LivenessStep.center => math.pi / 2,
        LivenessStep.blink => -math.pi / 2,
        LivenessStep.turnLeft => math.pi,
        LivenessStep.turnRight => 0,
      };

  static double _angleDelta(double a, double b) {
    var d = (a - b) % (2 * math.pi);
    if (d > math.pi) d -= 2 * math.pi;
    if (d < -math.pi) d += 2 * math.pi;
    return d;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = DawnDial.strokeOf(size.width);
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - stroke / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final arcAlpha = (1 - ticks).clamp(0.0, 1.0);

    // The continuous ring (timer / full). While the phone checks, this same line folds into
    // an interlaced eight-pointed star (khatam), so the loader is the ring itself, not a
    // spinner laid on top of it.
    if (arcAlpha > 0) {
      final fold = spinning.clamp(0.0, 1.0);
      if (fold < 0.002) {
        canvas.drawCircle(
            center,
            radius,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke
              ..color = track.withValues(alpha: track.a * arcAlpha));
      } else {
        _drawKhatam(canvas, center, radius, stroke, fold, arcAlpha);
      }
      final shown = value * (1 - fold);
      if (shown > 0.001) {
        canvas.drawArc(
            rect,
            -math.pi / 2,
            math.pi * 2 * shown,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke
              ..strokeCap = StrokeCap.round
              ..color = color.withValues(alpha: arcAlpha * (1 - fold)));
      }
    }

    // Face ticks.
    if (ticks > 0.01) {
      final f = face;
      final inner = radius - stroke * 0.9;
      final outer = radius + stroke * 0.55;
      final tickPaint = Paint()
        ..strokeWidth = math.max(1.5, size.width * 0.009)
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < _tickCount; i++) {
        final a = -math.pi / 2 + i * 2 * math.pi / _tickCount;
        var lit = 0.0;
        var owned = false;
        if (f != null) {
          if (f.success) {
            lit = 1;
            owned = true;
          } else {
            for (var s = 0; s < f.steps.length; s++) {
              final d = _angleDelta(a, _sideOf(f.steps[s])).abs();
              if (d > math.pi / 4 + 0.001) continue;
              owned = true;
              if (s < f.completed) {
                lit = 1;
              } else if (s == f.completed) {
                // The current side fills from its middle outwards as the user acts.
                lit = d <= (math.pi / 4) * f.stepProgress.clamp(0.0, 1.0) ? 1 : 0;
              }
            }
          }
        }
        final c = lit > 0
            ? color
            : (f?.problem ?? false)
                ? problem.withValues(alpha: owned ? 0.75 : 0.35)
                : tickIdle.withValues(alpha: tickIdle.a * (owned ? 1.6 : 0.8));
        tickPaint.color = c.withValues(alpha: c.a * ticks);
        // Ticks grow out of the ring as it morphs.
        final len = (outer - inner) * (lit > 0 ? 1.0 : 0.72) * ticks;
        final r0 = (inner + outer) / 2 - len / 2;
        final dir = Offset(math.cos(a), math.sin(a));
        canvas.drawLine(center + dir * r0, center + dir * (r0 + len), tickPaint);
      }
    }
  }

  /// Zigzag periods around the ring. Sixteen keeps each diamond large enough to read on a
  /// small phone and matches the sixteen-fold rosettes of Damascene woodwork.
  static const _periods = 16;

  /// Triangle wave, 0 at a tip and 1 at a valley, [_periods] times round the circle.
  static double _tri(double t) {
    final x = (t * _periods) % 1.0;
    return 1 - (2 * x - 1).abs();
  }

  /// The ring line, pushed inwards by [depth] along a zigzag that has moved [shift] periods.
  /// [mirror] swaps tips and valleys. At depth 0 both are exactly the circle, so the same
  /// line bends into the pattern and back.
  static Path _zigzag(Offset c, double radius, double depth, double shift, bool mirror) {
    final path = Path();
    const steps = _periods * 24;
    for (var k = 0; k <= steps; k++) {
      final t = k / steps;
      final w = _tri(t + shift / _periods);
      final r = radius - depth * (mirror ? 1 - w : w);
      final a = -math.pi / 2 + t * 2 * math.pi;
      final pt = c + Offset(math.cos(a), math.sin(a)) * r;
      k == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    return path..close();
  }

  void _drawKhatam(Canvas canvas, Offset c, double radius, double stroke, double fold, double alpha) {
    // The ring splits into two zigzags that cross each other: a band of diamonds, the
    // interlaced border of Islamic geometry. Its depth eases in, so the circle visibly bends.
    final eased = Curves.easeInOutCubic.transform(fold);
    final depth = radius * 0.075 * eased;
    final lineColor = Color.lerp(track, color, eased)!;
    final width = stroke * (1 - 0.6 * eased);
    // A brighter stretch travels round the band so the wait reads as progress.
    final glint = SweepGradient(
      colors: [
        lineColor.withValues(alpha: lineColor.a * 0.35),
        lineColor.withValues(alpha: lineColor.a * 0.35),
        lineColor,
        Color.lerp(lineColor, Colors.white, 0.35)!,
        lineColor.withValues(alpha: lineColor.a * 0.35),
      ],
      stops: const [0, 0.55, 0.85, 0.97, 1],
      transform: GradientRotation(-math.pi / 2 + spinPhase * 2 * math.pi),
    ).createShader(Rect.fromCircle(center: c, radius: radius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..shader = glint;
    // The band creeps round by one diamond per turn; the strands stay half a period apart so
    // every diamond stays closed.
    final shift = spinPhase;
    canvas.saveLayer(
        Rect.fromCircle(center: c, radius: radius + stroke), Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
    canvas.drawPath(_zigzag(c, radius, depth, shift, false), paint);
    canvas.drawPath(_zigzag(c, radius, depth, shift, true), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DialPainter o) =>
      o.value != value ||
      o.color != color ||
      o.track != track ||
      o.ticks != ticks ||
      o.spinning != spinning ||
      o.spinPhase != spinPhase ||
      o.face != face;
}
