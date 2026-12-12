import 'package:flutter/material.dart';

/// Launch intro, kept short and quiet, in the spirit of system launch animations
/// (Android recommends under a second for the mark; Apple asks that motion never makes
/// people wait). Every element carries meaning, nothing is decoration:
///
/// 1. The mihrab draws itself, from both feet up to the apex (the place of prayer).
/// 2. The worshipper rises into it (someone who came to pray at Fajr).
/// 3. A soft, translucent first light opens inside the doorway (the true dawn).
/// 4. The mark settles up and the name appears beneath it.
///
/// Flat 2D, the brand's calm colours, and one easing family (fast start, gentle settle).
/// When the app is ready the whole thing fades out into it. Tap to skip; reduce motion
/// skips it entirely (handled by the caller).
class FajrIntro extends StatefulWidget {
  /// True once the app has finished booting; the exit plays only after this.
  final bool ready;

  /// Called when the exit has finished and the intro can be removed.
  final VoidCallback onDone;

  const FajrIntro({super.key, required this.ready, required this.onDone});

  static const introDuration = Duration(milliseconds: 1300);
  static const exitDuration = Duration(milliseconds: 420);

  /// Same colour as the native launch screen, so Android hands over seamlessly.
  static const background = Color(0xFF15242F);

  @override
  State<FajrIntro> createState() => _FajrIntroState();
}

class _FajrIntroState extends State<FajrIntro> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: FajrIntro.introDuration);
  late final AnimationController _exit = AnimationController(vsync: this, duration: FajrIntro.exitDuration);

  @override
  void initState() {
    super.initState();
    _intro.addStatusListener((s) {
      if (s == AnimationStatus.completed && widget.ready) _exit.forward();
    });
    _exit.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    });
    _intro.forward();
  }

  @override
  void didUpdateWidget(covariant FajrIntro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && _intro.isCompleted && !_exit.isAnimating && !_exit.isCompleted) _exit.forward();
  }

  void _skip() {
    if (_intro.isAnimating) _intro.value = 1.0;
  }

  @override
  void dispose() {
    _intro.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _skip,
      child: Semantics(
        label: 'رجال الفجر',
        image: true,
        child: AnimatedBuilder(
          animation: Listenable.merge([_intro, _exit]),
          builder: (context, _) {
            final exit = Curves.easeInCubic.transform(_exit.value);
            return Opacity(
              opacity: 1 - exit,
              child: CustomPaint(
                size: Size.infinite,
                painter: DawnMarkPainter(
                  t: _intro.value * FajrIntro.introDuration.inMilliseconds / 1000,
                  exit: exit,
                  textDirection: Directionality.of(context),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

double _iv(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
const Curve _settle = Curves.easeOutCubic; // fast start, gentle settle
double _lerp(double a, double b, double x) => a + (b - a) * x;

abstract final class _C {
  static const bg = FajrIntro.background;
  static const arch = Color(0xFFF4EBDD); // soft cream
  static const figure = Color(0xFFE2BD8C); // muted sand, not bright gold
  static const dawnWarm = Color(0xFFE8C9A0);
  static const dawnCool = Color(0xFF9FB8CC);
}

/// Logo geometry, traced from the brand symbol (600 × 600 artboard).
abstract final class _Logo {
  static const center = Offset(314, 312);
  static const height = 430.0;
  static const stroke = 74.0;
  static const ground = 514.0;

  /// Each half from its foot up to the apex, so both sides draw at once.
  static final List<Path> halves = [
    Path()
      ..moveTo(150, ground)
      ..lineTo(150, 322)
      ..cubicTo(150, 228, 250, 168, 314, 127),
    Path()
      ..moveTo(478, ground)
      ..lineTo(478, 322)
      ..cubicTo(478, 228, 378, 168, 314, 127),
  ];

  /// The finished arch as one line (clean apex).
  static final Path arch = Path()
    ..moveTo(150, ground)
    ..lineTo(150, 322)
    ..cubicTo(150, 228, 250, 168, 314, 127)
    ..cubicTo(378, 168, 478, 228, 478, 322)
    ..lineTo(478, ground);

  /// The opening inside the arch (inner edge of the stroke).
  static final Path doorway = Path()
    ..moveTo(187, ground)
    ..lineTo(187, 326)
    ..cubicTo(187, 250, 262, 205, 314, 170)
    ..cubicTo(366, 205, 441, 250, 441, 326)
    ..lineTo(441, ground)
    ..close();

  static final Path figure = Path()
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
}

/// Paints one frame of the intro. Public for tests and previews.
class DawnMarkPainter extends CustomPainter {
  /// Seconds into the intro (0 … 1.3).
  final double t;

  /// 0 … 1 (eased), the exit.
  final double exit;
  final TextDirection textDirection;

  DawnMarkPainter({required this.t, required this.exit, required this.textDirection});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = _C.bg);

    final draw = _settle.transform(_iv(t, 0.0, 0.6));
    final rise = _settle.transform(_iv(t, 0.3, 0.85));
    final light = Curves.easeInOutSine.transform(_iv(t, 0.45, 1.15));
    final lift = _settle.transform(_iv(t, 0.7, 1.25));
    final name = _settle.transform(_iv(t, 0.8, 1.3));

    // First light along the bottom of the screen: a wide, very soft wash. It is the
    // same dawn as the light in the doorway, so the two brighten together.
    if (light > 0) {
      final r = Rect.fromLTWH(-w * 0.25, h * 0.55, w * 1.5, h * 0.9);
      canvas.drawOval(
        r,
        Paint()
          ..shader = RadialGradient(colors: [
            _C.dawnWarm.withValues(alpha: 0.16 * light),
            _C.dawnCool.withValues(alpha: 0.06 * light),
            _C.dawnCool.withValues(alpha: 0),
          ], stops: const [0.0, 0.55, 1.0])
              .createShader(r),
      );
    }

    final scale = (w * 0.30) / _Logo.height * 1.6;
    final groupShift = _lerp(0, -h * 0.05, lift);
    final c = Offset(w / 2, h * 0.47 + groupShift);

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(scale * _lerp(1.0, 0.97, exit));
    canvas.translate(-_Logo.center.dx, -_Logo.center.dy);

    // Light opening inside the doorway: translucent, so the dark still shows through.
    if (light > 0) {
      canvas.save();
      canvas.clipPath(_Logo.doorway);
      const b = Rect.fromLTRB(187, 170, 441, 514);
      canvas.drawRect(
        b,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              _C.dawnWarm.withValues(alpha: 0.30 * light),
              _C.dawnCool.withValues(alpha: 0.12 * light),
              _C.dawnCool.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.55, 1.0],
          ).createShader(b),
      );
      canvas.restore();
    }

    // The worshipper rises into place (clipped at the ground line).
    if (rise > 0) {
      canvas.save();
      canvas.clipRect(const Rect.fromLTRB(0, 0, 600, _Logo.ground + 0.5));
      canvas.translate(0, (1 - rise) * 150);
      canvas.drawPath(_Logo.figure, Paint()..color = _C.figure);
      canvas.restore();
    }

    // The mihrab draws itself from both feet to the apex.
    final archPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _Logo.stroke
      ..strokeJoin = StrokeJoin.round
      ..color = _C.arch;
    // The two halves join into one clean apex just before they meet.
    if (draw >= 0.97) {
      canvas.drawPath(_Logo.arch, archPaint);
    } else if (draw > 0) {
      for (final half in _Logo.halves) {
        final m = half.computeMetrics().first;
        canvas.drawPath(m.extractPath(0, m.length * draw), archPaint);
      }
    }
    canvas.restore();

    // The name.
    if (name > 0) {
      final fontSize = (w * 0.085).clamp(22.0, 40.0);
      final tp = TextPainter(
        textDirection: textDirection,
        textAlign: TextAlign.center,
        text: TextSpan(
          text: 'رجال الفجر',
          style: TextStyle(
            fontFamily: 'NotoKufiArabic',
            fontWeight: FontWeight.w700,
            fontSize: fontSize,
            height: 1.2,
            color: _C.arch.withValues(alpha: 0.92 * name),
          ),
        ),
      )..layout(maxWidth: w);
      final top = c.dy + (_Logo.height * 0.5 + 10) * scale + 22 + (1 - name) * 10;
      tp.paint(canvas, Offset(w / 2 - tp.width / 2, top));
    }
  }

  @override
  bool shouldRepaint(DawnMarkPainter old) => old.t != t || old.exit != exit;
}
