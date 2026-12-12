import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Opening sequence, "First Light".
///
/// The story of Fajr in about three seconds: the night sky over the curve of the earth,
/// then the true dawn (الفجر الصادق) spreads sideways along the horizon. A beam of that
/// light rises, scattered points of light spiral in and collapse into one spark, and the
/// spark draws the mihrab arch in light. The arch turns to polished metal and tilts into
/// place, the worshipper rises inside it, and the name appears.
/// When the app is ready, the camera flies through the mihrab door into the app.
///
/// Everything is drawn in code (no video or image assets), so it stays sharp on every
/// screen and adds almost nothing to the APK. Tap to skip.
class FajrIntro extends StatefulWidget {
  /// True once the app has finished booting; the exit plays only after this.
  final bool ready;

  /// Called when the exit has finished and the intro can be removed.
  final VoidCallback onDone;

  const FajrIntro({super.key, required this.ready, required this.onDone});

  /// Length of the opening, before the logo idles waiting for [ready].
  static const introDuration = Duration(milliseconds: 3400);
  static const exitDuration = Duration(milliseconds: 950);

  @override
  State<FajrIntro> createState() => _FajrIntroState();
}

class _FajrIntroState extends State<FajrIntro> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: FajrIntro.introDuration);
  late final AnimationController _idle = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final AnimationController _exit = AnimationController(vsync: this, duration: FajrIntro.exitDuration);
  bool _hapticDone = false;

  @override
  void initState() {
    super.initState();
    _intro.addListener(_maybeHaptic);
    _intro.addStatusListener((s) {
      if (s == AnimationStatus.completed) _afterIntro();
    });
    _exit.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    });
    _intro.forward();
  }

  void _maybeHaptic() {
    // A soft knock exactly when the spark ignites the arch.
    if (!_hapticDone && _intro.value * _T.total >= _T.spark) {
      _hapticDone = true;
      HapticFeedback.lightImpact();
    }
  }

  void _afterIntro() {
    if (widget.ready) {
      _exit.forward();
    } else {
      _idle.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant FajrIntro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && _intro.isCompleted && !_exit.isAnimating && !_exit.isCompleted) {
      _idle.stop();
      _exit.forward();
    }
  }

  void _skip() {
    if (_intro.isAnimating) _intro.value = 1.0;
  }

  @override
  void dispose() {
    _intro.dispose();
    _idle.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = Directionality.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _skip,
      child: Semantics(
        label: 'رجال الفجر',
        image: true,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: Listenable.merge([_intro, _idle, _exit]),
            builder: (context, _) => CustomPaint(
              size: Size.infinite,
              painter: FirstLightPainter(
                t: _intro.value * _T.total,
                idle: _intro.isCompleted ? _idle.value : 0.0,
                exit: _exit.value,
                textDirection: dir,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Timeline of the opening, in seconds.
abstract final class _T {
  static const total = 3.4;
  static const spark = 1.62; // motes collapse into one point
}

double _iv(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _out(double x) => Curves.easeOutCubic.transform(x);
double _inOut(double x) => Curves.easeInOutCubic.transform(x);
double _lerp(double a, double b, double x) => a + (b - a) * x;

/// Brand colours (match the app icon and dark palette).
abstract final class _C {
  static const night = Color(0xFF0A1117);
  static const deep = Color(0xFF04070B);
  static const cream = Color(0xFFFFF2D8);
  static const gold = Color(0xFFF4BB70);
  static const amber = Color(0xFFC9873A);
  static const rose = Color(0xFFFF8D7E);
  static const dawnBlue = Color(0xFF8FC6FF);
}

/// Logo geometry, traced from the brand symbol (600 × 600 artboard).
abstract final class _Logo {
  static const center = Offset(314, 301);
  static const height = 430.0;
  static const strokeWidth = 74.0;

  /// The arch as a centre line from the apex down each leg (both start at the apex, so
  /// the light can pour down both sides at once).
  static final Path archTrace = () {
    final p = Path()
      ..moveTo(314, 127)
      ..cubicTo(250, 168, 150, 228, 150, 322)
      ..lineTo(150, 514)
      ..moveTo(314, 127)
      ..cubicTo(378, 168, 478, 228, 478, 322)
      ..lineTo(478, 514);
    return p;
  }();

  /// The same arch as one continuous line (left foot → apex → right foot), so the body
  /// has a clean rounded apex instead of two strokes meeting at an angle.
  static final Path archBody = () {
    return Path()
      ..moveTo(150, 514)
      ..lineTo(150, 322)
      ..cubicTo(150, 228, 250, 168, 314, 127)
      ..cubicTo(378, 168, 478, 228, 478, 322)
      ..lineTo(478, 514);
  }();

  /// The worshipper standing in the mihrab.
  static final Path figure = () {
    return Path()
      ..moveTo(291, 288)
      ..quadraticBezierTo(291, 274, 304, 267)
      ..lineTo(332, 251)
      ..quadraticBezierTo(356, 240, 356, 268)
      ..lineTo(356, 405)
      ..lineTo(409, 474)
      ..quadraticBezierTo(426, 503, 393, 512)
      ..lineTo(232, 512)
      ..quadraticBezierTo(198, 506, 220, 481)
      ..lineTo(291, 418)
      ..close();
  }();

  /// Centre of the open doorway of the arch: the camera flies through here.
  static const door = Offset(314, 360);
}

class _Star {
  final double x, y, r, phase, speed;
  const _Star(this.x, this.y, this.r, this.phase, this.speed);
}

class _Mote {
  final double angle, radius, delay, size, spin;
  const _Mote(this.angle, this.radius, this.delay, this.size, this.spin);
}

final List<_Star> _stars = () {
  final rnd = math.Random(1446);
  return List.generate(150, (_) {
    final y = math.pow(rnd.nextDouble(), 1.35).toDouble() * 0.86;
    return _Star(rnd.nextDouble(), y, 0.35 + rnd.nextDouble() * 1.15, rnd.nextDouble() * math.pi * 2, 0.6 + rnd.nextDouble() * 1.8);
  });
}();

final List<_Mote> _motes = () {
  final rnd = math.Random(5);
  return List.generate(84, (_) => _Mote(
        rnd.nextDouble() * math.pi * 2,
        0.35 + rnd.nextDouble() * 0.75,
        rnd.nextDouble() * 0.45,
        0.8 + rnd.nextDouble() * 1.8,
        1.6 + rnd.nextDouble() * 1.6,
      ));
}();

/// Paints one frame of the intro. Public for tests/goldens.
class FirstLightPainter extends CustomPainter {
  /// Seconds into the opening (0 … 3.4).
  final double t;

  /// 0 … 1, loops while waiting for the app to be ready.
  final double idle;

  /// 0 … 1, the fly-through exit.
  final double exit;

  final TextDirection textDirection;

  FirstLightPainter({required this.t, required this.idle, required this.exit, required this.textDirection});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final logoC = Offset(w / 2, h * 0.40);
    final logoScale = math.min(w * 0.46, h * 0.27) / _Logo.height;

    // Exit: warp factor and end fade (the app underneath shows through).
    final warp = Curves.easeInCubic.transform(_iv(exit, 0.0, 0.85));
    final fadeAll = 1.0 - _iv(exit, 0.72, 1.0);

    canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, fadeAll));

    _sky(canvas, size, warp);
    _stars_(canvas, size, logoC, warp);
    final limbY = _horizon(canvas, size, warp);
    _beam(canvas, size, logoC, limbY);
    _motes_(canvas, size, logoC);
    _logo(canvas, size, logoC, logoScale, warp);
    _wordmark(canvas, size, logoC, logoScale, warp);
    _flash(canvas, size, logoC, logoScale);
    _exitGlow(canvas, size, logoC, logoScale, warp);

    canvas.restore();
  }

  // ── Sky ──────────────────────────────────────────────────────────────────────
  void _sky(Canvas canvas, Size size, double warp) {
    final rect = Offset.zero & size;
    final dawn = _out(_iv(t, 0.6, 2.6));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, 0),
          Offset(0, size.height),
          [
            _C.deep,
            Color.lerp(_C.night, const Color(0xFF101C2A), dawn)!,
            Color.lerp(_C.night, const Color(0xFF1B2433), dawn)!,
          ],
          const [0.0, 0.62, 1.0],
        ),
    );
  }

  void _stars_(Canvas canvas, Size size, Offset c, double warp) {
    final appear = _iv(t, 0.0, 0.9);
    if (appear <= 0) return;
    final phase = t + idle * 2.6;
    final dot = Paint();
    final streak = Paint()..strokeCap = StrokeCap.round;
    for (final s in _stars) {
      var p = Offset(s.x * size.width, s.y * size.height);
      final tw = 0.55 + 0.45 * math.sin(phase * s.speed * 2.2 + s.phase);
      // Stars near the horizon fade as dawn brightens it.
      final dawnFade = 1.0 - _iv(t, 1.0, 3.0) * _iv(s.y, 0.45, 0.86) * 0.85;
      final a = (appear * tw * dawnFade).clamp(0.0, 1.0);
      if (warp > 0) {
        // Hyperspace: stars streak away from the door as we fly through it.
        final dir = p - c;
        final head = c + dir * (1 + warp * 2.6);
        final tail = c + dir * (1 + warp * 1.2);
        streak
          ..color = _C.cream.withValues(alpha: a * (0.4 + 0.6 * warp))
          ..strokeWidth = s.r * (1 + warp * 1.5);
        canvas.drawLine(tail, head, streak);
        continue;
      }
      dot.color = _C.cream.withValues(alpha: a * 0.9);
      canvas.drawCircle(p, s.r, dot);
    }
  }

  // ── Earth and the true dawn ────────────────────────────────────────────────────
  double _horizon(Canvas canvas, Size size, double warp) {
    final w = size.width, h = size.height;
    final rise = _out(_iv(t, 0.0, 1.1));
    final limbY = _lerp(h * 1.06, h * 0.84, rise) + warp * h * 0.5;
    final R = w * 1.7;
    final center = Offset(w / 2, limbY + R);

    // Atmosphere glow above the limb (the horizontal band of true dawn).
    final spread = _inOut(_iv(t, 0.55, 1.9));
    final breathe = 0.85 + 0.15 * math.sin(idle * math.pi * 2);
    if (spread > 0) {
      final band = Rect.fromCenter(center: Offset(w / 2, limbY), width: w * (0.3 + 1.5 * spread), height: h * 0.16 * (0.4 + 0.6 * spread));
      canvas.drawOval(
        band,
        Paint()
          ..shader = ui.Gradient.radial(band.center, band.width / 2, [
            _C.gold.withValues(alpha: 0.42 * spread * breathe),
            _C.rose.withValues(alpha: 0.16 * spread * breathe),
            _C.dawnBlue.withValues(alpha: 0.0),
          ], const [0.0, 0.45, 1.0])
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
      );
    }

    // The earth itself.
    canvas.drawCircle(
      center,
      R,
      Paint()
        ..shader = ui.Gradient.radial(Offset(w / 2, limbY), w * 0.9, [
          const Color(0xFF15222F),
          const Color(0xFF0A121A),
          _C.deep,
        ], const [0.0, 0.35, 1.0]),
    );

    // Rim light igniting from the centre outward along the limb.
    final rect = Rect.fromCircle(center: center, radius: R);
    final halfSpan = 0.05 + 0.5 * spread;
    final shader = SweepGradient(
      startAngle: 0,
      endAngle: halfSpan * 2,
      transform: GradientRotation(-math.pi / 2 - halfSpan),
      colors: [
        _C.dawnBlue.withValues(alpha: 0.0),
        _C.dawnBlue.withValues(alpha: 0.5),
        _C.rose,
        _C.gold,
        Colors.white,
        _C.gold,
        _C.rose,
        _C.dawnBlue.withValues(alpha: 0.5),
        _C.dawnBlue.withValues(alpha: 0.0),
      ],
      stops: const [0.0, 0.12, 0.3, 0.42, 0.5, 0.58, 0.7, 0.88, 1.0],
    ).createShader(rect);
    final rimAlpha = _iv(t, 0.35, 0.8);
    if (rimAlpha > 0) {
      canvas.saveLayer(rect.inflate(40), Paint()..color = Color.fromRGBO(0, 0, 0, rimAlpha));
      canvas.drawArc(rect, -math.pi / 2 - halfSpan, halfSpan * 2, false, Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
      canvas.drawArc(rect, -math.pi / 2 - halfSpan, halfSpan * 2, false, Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2);
      canvas.restore();
    }

    // Anamorphic sun flare where the light breaks over the horizon.
    final flare = _iv(t, 0.75, 1.15) * (1 - _iv(t, 1.5, 2.6) * 0.65) * breathe;
    if (flare > 0) {
      final p = Offset(w / 2, limbY);
      canvas.drawCircle(p, 26 * flare, Paint()
        ..shader = ui.Gradient.radial(p, 26 * flare, [Colors.white.withValues(alpha: flare), _C.gold.withValues(alpha: 0)])
        ..blendMode = BlendMode.plus);
      final streakRect = Rect.fromCenter(center: p, width: w * 1.4 * flare, height: 3);
      canvas.drawRect(streakRect, Paint()
        ..shader = ui.Gradient.linear(streakRect.centerLeft, streakRect.centerRight, [
          _C.dawnBlue.withValues(alpha: 0),
          _C.cream.withValues(alpha: 0.85 * flare),
          _C.dawnBlue.withValues(alpha: 0),
        ], const [0.0, 0.5, 1.0])
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5)
        ..blendMode = BlendMode.plus);
    }
    return limbY;
  }

  // ── Beam of light rising to the logo ───────────────────────────────────────────
  void _beam(Canvas canvas, Size size, Offset c, double limbY) {
    final grow = _out(_iv(t, 0.9, 1.5));
    final fade = 1 - _iv(t, 1.6, 2.2);
    if (grow <= 0 || fade <= 0) return;
    final top = Offset(c.dx, _lerp(limbY, c.dy, grow));
    final bottom = Offset(c.dx, limbY);
    final paint = Paint()
      ..shader = ui.Gradient.linear(bottom, top, [_C.gold.withValues(alpha: 0.75 * fade), _C.cream.withValues(alpha: 0.0)])
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    canvas.drawLine(bottom, top, paint
      ..strokeWidth = 14
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    canvas.drawLine(bottom, top, Paint()
      ..shader = ui.Gradient.linear(bottom, top, [Colors.white.withValues(alpha: 0.9 * fade), _C.cream.withValues(alpha: 0)])
      ..strokeWidth = 1.6);
  }

  // ── Points of light spiralling into one spark ──────────────────────────────────
  void _motes_(Canvas canvas, Size size, Offset c) {
    if (t < 0.3 || t > _T.spark + 0.05) return;
    final reach = size.shortestSide;
    final paint = Paint()..blendMode = BlendMode.plus;
    final trail = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    for (final m in _motes) {
      final p = _iv(t, 0.3 + m.delay * 0.6, _T.spark);
      if (p <= 0) continue;
      final k = Curves.easeInQuart.transform(p);
      Offset at(double kk) {
        final r = m.radius * reach * (1 - kk);
        final a = m.angle + kk * m.spin * math.pi;
        // Tilted orbit, like rings seen at an angle.
        return c + Offset(math.cos(a) * r, math.sin(a) * r * 0.42);
      }

      final pos = at(k);
      final alpha = _iv(p, 0.0, 0.25) * (1 - _iv(p, 0.92, 1.0));
      final col = Color.lerp(_C.dawnBlue, _C.gold, k)!;
      trail
        ..color = col.withValues(alpha: 0.55 * alpha)
        ..strokeWidth = m.size * 0.9;
      canvas.drawLine(at((k - 0.06).clamp(0.0, 1.0)), pos, trail);
      paint
        ..color = col.withValues(alpha: alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
      canvas.drawCircle(pos, m.size * 1.6, paint);
      paint
        ..color = Colors.white.withValues(alpha: alpha)
        ..maskFilter = null;
      canvas.drawCircle(pos, m.size * 0.6, paint);
    }
  }

  // ── The mihrab: traced in light, then polished metal ────────────────────────────
  void _logo(Canvas canvas, Size size, Offset c, double scale, double warp) {
    final trace = _inOut(_iv(t, _T.spark, 2.35));
    if (trace <= 0) return;
    final fill = _out(_iv(t, 2.05, 2.75));
    final figureIn = _out(_iv(t, 2.35, 3.0));

    // Fly-through: grow exponentially around the doorway.
    final fly = math.pow(34.0, warp).toDouble();

    canvas.save();
    canvas.translate(c.dx, c.dy);
    // 3D settle: the arch swings in from an angle and lands flat.
    final tilt = (1 - Curves.easeOutBack.transform(_iv(t, _T.spark, 2.95))) * 0.95;
    final m = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateY(tilt)
      ..rotateX(tilt * -0.35);
    canvas.transform(m.storage);
    canvas.scale(scale * fly);
    final door = _Logo.door - _Logo.center;
    canvas.translate(-door.dx * (1 - 1 / fly), -door.dy * (1 - 1 / fly));
    canvas.translate(-_Logo.center.dx, -_Logo.center.dy);

    // Halo behind the worshipper.
    final haloA = figureIn * (0.75 + 0.25 * math.sin(idle * math.pi * 2)) * (1 - warp);
    if (haloA > 0) {
      canvas.drawCircle(const Offset(323, 420), 190, Paint()
        ..shader = ui.Gradient.radial(const Offset(323, 420), 190, [_C.gold.withValues(alpha: 0.35 * haloA), _C.gold.withValues(alpha: 0)]));
    }

    // Light tracing the centre line.
    final traced = Path();
    for (final metric in _Logo.archTrace.computeMetrics()) {
      traced.addPath(metric.extractPath(0, metric.length * trace), Offset.zero);
    }
    final lightFade = 1 - _iv(t, 2.5, 3.1) * 0.85;
    canvas.drawPath(traced, Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 30
      ..color = _C.gold.withValues(alpha: 0.55 * lightFade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22)
      ..blendMode = BlendMode.plus);

    // The body is cut from the continuous arch, symmetric around the apex.
    final bodyMetric = _Logo.archBody.computeMetrics().first;
    final half = bodyMetric.length / 2;
    final body = bodyMetric.extractPath(half * (1 - trace), half * (1 + trace));

    // Metal body: grows from a thin filament to the full stroke.
    final bodyW = _lerp(5, _Logo.strokeWidth, fill);
    final bounds = const Rect.fromLTWH(110, 89, 410, 425);
    // Bevel: a darker base, then the polished face slightly inset and lifted.
    canvas.drawPath(body, Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = bodyW
      ..shader = ui.Gradient.linear(bounds.topLeft, bounds.bottomRight, const [Color(0xFF8E7558), Color(0xFFBFA27A), Color(0xFF6E5A44)], const [0.0, 0.5, 1.0]));
    canvas.save();
    canvas.translate(-1.5, -2.5);
    // Polished face: chrome-style bands (sky, warm horizon reflection, bright ground line).
    canvas.drawPath(body, Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = math.max(2.5, bodyW - 7)
      ..shader = ui.Gradient.linear(
        bounds.topCenter,
        bounds.bottomCenter,
        const [
          Colors.white,
          _C.cream,
          Color(0xFFE2C392),
          Color(0xFF7D5D3B),
          Color(0xFFFFF4DE),
          Color(0xFFD9BC8E),
          Color(0xFFF7E6C6),
          Color(0xFFB8976B),
        ],
        const [0.0, 0.2, 0.42, 0.5, 0.56, 0.72, 0.9, 1.0],
      ));
    canvas.restore();
    // Fine edge highlight on the upper-left rim, like light catching a bevel.
    if (fill > 0.5) {
      canvas.save();
      canvas.translate(-(bodyW - 7) / 2 + 2, -3);
      canvas.drawPath(body, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = Colors.white.withValues(alpha: 0.55 * _iv(fill, 0.5, 1.0))
        ..blendMode = BlendMode.plus);
      canvas.restore();
    }

    // Moving specular highlight across the metal: once on arrival, then while idling.
    final sweep = t < _T.total ? _iv(t, 2.45, 3.3) : idle;
    if (fill > 0.3 && sweep > 0 && sweep < 1) {
      final x = _lerp(-0.3, 1.3, Curves.easeInOutSine.transform(sweep));
      canvas.drawPath(body, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = bodyW - 7
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.linear(
          bounds.topLeft,
          bounds.bottomRight,
          [Colors.transparent, Colors.white.withValues(alpha: 0.85), Colors.transparent],
          [(x - 0.1).clamp(0.0, 1.0), x.clamp(0.0, 1.0), (x + 0.1).clamp(0.0, 1.0)],
        ));
    }

    // Comet heads riding the trace.
    if (trace < 1) {
      for (final metric in _Logo.archTrace.computeMetrics()) {
        final tan = metric.getTangentForOffset(metric.length * trace);
        if (tan == null) continue;
        canvas.drawCircle(tan.position, 26, Paint()
          ..color = _C.gold.withValues(alpha: 0.9)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16)
          ..blendMode = BlendMode.plus);
        canvas.drawCircle(tan.position, 8, Paint()..color = Colors.white);
      }
    }

    // The worshipper rises into the mihrab.
    final figA = figureIn * (1 - _iv(warp, 0.0, 0.35));
    if (figA > 0) {
      canvas.save();
      canvas.clipRect(const Rect.fromLTRB(0, 0, 600, 516));
      canvas.translate(0, (1 - figureIn) * 140);
      canvas.drawPath(_Logo.figure, Paint()
        ..color = _C.gold.withValues(alpha: 0.6 * figA)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 20));
      canvas.drawPath(_Logo.figure, Paint()
        ..shader = ui.Gradient.linear(const Offset(323, 245), const Offset(323, 512), [
          const Color(0xFFFFE6B5).withValues(alpha: figA),
          _C.gold.withValues(alpha: figA),
          _C.amber.withValues(alpha: figA),
        ], const [0.0, 0.55, 1.0]));
      canvas.restore();
    }

    canvas.restore();
  }

  // ── Wordmark ───────────────────────────────────────────────────────────────────
  void _wordmark(Canvas canvas, Size size, Offset c, double scale, double warp) {
    final inT = _out(_iv(t, 2.6, 3.3));
    final a = inT * (1 - _iv(warp, 0.0, 0.25));
    if (a <= 0) return;
    final w = size.width;
    final fontSize = (w * 0.105).clamp(26.0, 48.0);
    final title = TextPainter(
      textDirection: textDirection,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: 'رجال الفجر',
        style: TextStyle(
          fontFamily: 'NotoKufiArabic',
          fontWeight: FontWeight.w700,
          fontSize: fontSize,
          height: 1.2,
          foreground: Paint()
            ..shader = ui.Gradient.linear(Offset(0, 0), Offset(0, fontSize * 1.2), const [Colors.white, _C.cream, _C.gold], const [0.0, 0.5, 1.0]),
        ),
      ),
    )..layout(maxWidth: w);
    final subtitle = TextPainter(
      textDirection: textDirection,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: 'الصلاةُ خيرٌ من النوم',
        style: TextStyle(
          fontFamily: 'NotoSansArabic',
          fontSize: (fontSize * 0.36).clamp(12.0, 17.0),
          height: 1.4,
          color: _C.cream.withValues(alpha: 0.62),
        ),
      ),
    )..layout(maxWidth: w);

    final top = c.dy + _Logo.height * scale * 0.56 + 18;
    final blur = (1 - inT) * 14;
    final rise = (1 - inT) * 14;
    final grow = _lerp(1.12, 1.0, inT);

    canvas.save();
    canvas.translate(w / 2, top + title.height / 2 + rise);
    canvas.scale(grow);
    final layerPaint = Paint()..color = Color.fromRGBO(0, 0, 0, a);
    if (blur > 0.2) layerPaint.imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur);
    canvas.saveLayer(Rect.fromCenter(center: Offset.zero, width: w * 1.2, height: title.height * 3), layerPaint);
    title.paint(canvas, Offset(-title.width / 2, -title.height / 2));
    canvas.restore();
    canvas.restore();

    final subA = _iv(t, 2.95, 3.4) * (1 - _iv(warp, 0.0, 0.25));
    if (subA > 0) {
      canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, subA));
      subtitle.paint(canvas, Offset(w / 2 - subtitle.width / 2, top + title.height + 4 + (1 - subA) * 8));
      canvas.restore();
    }
  }

  // ── Spark and shockwave when the motes collapse ─────────────────────────────────
  void _flash(Canvas canvas, Size size, Offset c, double scale) {
    final k = _iv(t, _T.spark - 0.04, _T.spark + 0.55);
    if (k <= 0 || k >= 1) return;
    final burst = math.sin(k * math.pi);
    canvas.drawCircle(c, size.shortestSide * 0.22 * burst, Paint()
      ..shader = ui.Gradient.radial(c, size.shortestSide * 0.22 * burst + 0.1, [
        Colors.white.withValues(alpha: 0.95 * burst),
        _C.gold.withValues(alpha: 0.35 * burst),
        _C.gold.withValues(alpha: 0),
      ], const [0.0, 0.35, 1.0])
      ..blendMode = BlendMode.plus);
    final ring = _out(k);
    canvas.drawOval(
      Rect.fromCenter(center: c, width: size.width * 1.6 * ring, height: size.width * 0.62 * ring),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * (1 - ring) + 0.5
        ..color = _C.cream.withValues(alpha: 0.75 * (1 - ring))
        ..blendMode = BlendMode.plus,
    );
  }

  // ── Bright dawn wash as we pass through the door ────────────────────────────────
  void _exitGlow(Canvas canvas, Size size, Offset c, double scale, double warp) {
    final k = _iv(exit, 0.35, 0.9);
    if (k <= 0) return;
    final p = c + (_Logo.door - _Logo.center) * scale;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(p, size.longestSide * (0.2 + k), [
          _C.cream.withValues(alpha: 0.9 * k),
          _C.gold.withValues(alpha: 0.5 * k),
          _C.gold.withValues(alpha: 0),
        ], const [0.0, 0.5, 1.0])
        ..blendMode = BlendMode.plus,
    );
  }

  @override
  bool shouldRepaint(FirstLightPainter old) => old.t != t || old.idle != idle || old.exit != exit;
}
