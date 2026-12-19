import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'tokens.dart';

/// SIGNATURE: the dawn horizon. A soft sun rises behind a horizon line — the exact
/// moment the app is about. Used on Welcome, the registration success and the
/// check-in celebration. Rises once (≈1.4s); static under reduced motion.
class DawnHorizon extends StatefulWidget {
  final double height;
  final double progress; // 0 = night, 1 = full first light (target of the rise)
  final Widget? child;

  const DawnHorizon({super.key, this.height = 260, this.progress = 1, this.child});

  @override
  State<DawnHorizon> createState() => _DawnHorizonState();
}

class _DawnHorizonState extends State<DawnHorizon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = Motion.enter.transform(_c.value) * widget.progress;
          return CustomPaint(
            painter: _DawnPainter(t: t, dark: dark, accent: p.accent, background: p.background),
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _DawnPainter extends CustomPainter {
  final double t;
  final bool dark;
  final Color accent;
  final Color background;

  _DawnPainter({required this.t, required this.dark, required this.accent, required this.background});

  @override
  void paint(Canvas canvas, Size size) {
    final horizonY = size.height * 0.72;
    // Drawn for a 260pt-tall hero; everything scales down for smaller tiles.
    final k = (size.height / 260).clamp(0.4, 1.0);
    final center = Offset(size.width / 2, horizonY + k * (60 - 110 * t));

    // Sky glow
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: (dark ? 0.55 : 0.6) * t),
          const Color(0xFFE98B6D).withValues(alpha: 0.22 * t),
          background.withValues(alpha: 0),
        ],
        stops: const [0, 0.45, 1],
      ).createShader(Rect.fromCircle(center: center, radius: size.width * 0.75));
    canvas.drawRect(Offset.zero & size, glow);

    // Sun disc, clipped by the horizon
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width, horizonY));
    final sun = Paint()
      ..shader = const RadialGradient(colors: [Color(0xFFFFF2D8), Color(0xFFF4BB70)]).createShader(Rect.fromCircle(center: center, radius: 46 * k));
    canvas.drawCircle(center, 46 * k, sun);
    canvas.restore();

    // Horizon line with soft fade at both ends
    final line = Paint()
      ..shader = LinearGradient(colors: [
        accent.withValues(alpha: 0),
        accent.withValues(alpha: 0.9),
        accent.withValues(alpha: 0),
      ]).createShader(Rect.fromLTWH(0, horizonY, size.width, 2))
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(size.width * 0.08, horizonY), Offset(size.width * 0.92, horizonY), line);

    // Minaret silhouette on the horizon
    final m = Paint()..color = (dark ? const Color(0xFF060B10) : const Color(0xFF15242F)).withValues(alpha: dark ? 0.9 : 0.85);
    final baseX = size.width * 0.74;
    final path = Path()
      ..moveTo(baseX - 9 * k, horizonY)
      ..lineTo(baseX - 9 * k, horizonY - 64 * k)
      ..lineTo(baseX - 13 * k, horizonY - 64 * k)
      ..lineTo(baseX - 13 * k, horizonY - 70 * k)
      ..lineTo(baseX - 7 * k, horizonY - 72 * k)
      ..quadraticBezierTo(baseX, horizonY - 96 * k, baseX + 7 * k, horizonY - 72 * k)
      ..lineTo(baseX + 13 * k, horizonY - 70 * k)
      ..lineTo(baseX + 13 * k, horizonY - 64 * k)
      ..lineTo(baseX + 9 * k, horizonY - 64 * k)
      ..lineTo(baseX + 9 * k, horizonY)
      ..close();
    canvas.drawPath(path, m);
    final dome = Path()
      ..moveTo(baseX - 64 * k, horizonY)
      ..quadraticBezierTo(baseX - 40 * k, horizonY - 52 * k, baseX - 16 * k, horizonY)
      ..close();
    canvas.drawPath(dome, m);
  }

  @override
  bool shouldRepaint(_DawnPainter old) => old.t != t || old.dark != dark;
}

/// Circular progress ring with rounded caps; animates to [value] (0..1).
class ProgressRing extends StatelessWidget {
  final double value;
  final double size;
  final double stroke;
  final Color? color;
  final Color? track;
  final Widget? center;

  const ProgressRing({super.key, required this.value, this.size = 120, this.stroke = 10, this.color, this.track, this.center});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.clamp(0, 1)),
      duration: Motion.of(context, const Duration(milliseconds: 900)),
      curve: Motion.enter,
      builder: (context, v, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(value: v, stroke: stroke, color: color ?? p.accent, track: track ?? p.surfaceRaised),
          child: Center(child: center),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final double stroke;
  final Color color;
  final Color track;

  _RingPainter({required this.value, required this.stroke, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, base..color = track);
    if (value > 0) {
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value, false, base..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color || old.track != track;
}

/// One-shot celebratory particle burst (peak moment). Plays once when built.
class ConfettiBurst extends StatefulWidget {
  final Widget child;
  final bool play;

  const ConfettiBurst({super.key, required this.child, this.play = true});

  @override
  State<ConfettiBurst> createState() => _ConfettiBurstState();
}

class _ConfettiBurstState extends State<ConfettiBurst> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  final _rand = math.Random(7);
  late final List<_Particle> _particles = List.generate(26, (i) {
    final angle = (i / 26) * math.pi * 2 + _rand.nextDouble() * 0.3;
    return _Particle(angle: angle, speed: 90 + _rand.nextDouble() * 90, size: 4 + _rand.nextDouble() * 5, hue: i % 3);
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.play && !Motion.reduced(context) && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final colors = [p.accent, p.success, const Color(0xFFFFF2D8)];
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        widget.child,
        IgnorePointer(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              if (_c.value == 0 || _c.value == 1) return const SizedBox.shrink();
              final t = Curves.easeOutCubic.transform(_c.value);
              return CustomPaint(
                size: const Size(10, 10),
                painter: _ConfettiPainter(_particles, t, colors),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Particle {
  final double angle;
  final double speed;
  final double size;
  final int hue;

  _Particle({required this.angle, required this.speed, required this.size, required this.hue});
}

class _ConfettiPainter extends CustomPainter {
  final List<_Particle> particles;
  final double t;
  final List<Color> colors;

  _ConfettiPainter(this.particles, this.t, this.colors);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    for (final pt in particles) {
      final d = pt.speed * t;
      final pos = c + Offset(math.cos(pt.angle) * d, math.sin(pt.angle) * d + 60 * t * t);
      final paint = Paint()..color = colors[pt.hue].withValues(alpha: (1 - t).clamp(0, 1));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: pos, width: pt.size, height: pt.size * 1.6), Radius.circular(pt.size)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}

/// Apple-style PIN entry: dots + large round keypad (no system keyboard needed).
class PinPad extends StatelessWidget {
  final String value;
  final int length;
  final ValueChanged<String> onChanged;
  final int shakeTrigger;
  final String? error;

  const PinPad({super.key, required this.value, required this.onChanged, this.length = 4, this.shakeTrigger = 0, this.error});

  void _tap(String d) {
    if (value.length >= length) return;
    HapticFeedback.lightImpact();
    onChanged(value + d);
  }

  void _back() {
    if (value.isEmpty) return;
    HapticFeedback.selectionClick();
    onChanged(value.substring(0, value.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    Widget key(String d, {String? sub}) => Pressable(
          onTap: () => _tap(d),
          haptic: false,
          pressedScale: 0.9,
          semanticLabel: d,
          child: Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(color: p.surfaceRaised, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text(d, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w400, color: p.label, fontFamily: 'NotoSansArabic')),
          ),
        );

    final rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Shake(
          trigger: shakeTrigger,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(length, (i) {
                final filled = i < value.length;
                return AnimatedContainer(
                  duration: Motion.of(context, Motion.fast),
                  curve: Curves.easeOutBack,
                  margin: const EdgeInsets.symmetric(horizontal: 9),
                  width: filled ? 16 : 14,
                  height: filled ? 16 : 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled ? (error != null ? p.danger : p.label) : Colors.transparent,
                    border: Border.all(color: error != null ? p.danger : p.secondaryLabel, width: 1.6),
                  ),
                );
              }),
            ),
          ),
        ),
        SizedBox(
          height: 36,
          child: Center(
            child: SwapTransition(
              child: error == null
                  ? const SizedBox.shrink(key: ValueKey('noerr'))
                  : Text(error!, key: ValueKey(error), style: TextStyle(color: p.danger, fontWeight: FontWeight.w700, fontSize: 13.5)),
            ),
          ),
        ),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    for (final d in r) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: key(d)),
                  ]),
                ),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const SizedBox(width: 100),
                key('0'),
                SizedBox(
                  width: 100,
                  child: Center(
                    child: Pressable(
                      onTap: value.isEmpty ? null : _back,
                      semanticLabel: 'حذف',
                      pressedScale: 0.85,
                      child: SizedBox(width: 64, height: 64, child: Icon(Icons.backspace_outlined, color: p.label, size: 26)),
                    ),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}

/// Round avatar with initials, coloured deterministically from the name.
class InitialsAvatar extends StatelessWidget {
  final String name;
  final double size;

  const InitialsAvatar({super.key, required this.name, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? '؟' : trimmed.characters.first;
    final palette = [p.accent, p.success, p.info, const Color(0xFFE98B6D), const Color(0xFFB79CFF)];
    final color = palette[trimmed.hashCode.abs() % palette.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.22), shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(initial, style: TextStyle(fontFamily: 'NotoKufiArabic', fontFamilyFallback: const ['NotoSansArabic', 'Roboto'], fontWeight: FontWeight.w700, fontSize: size * 0.42, color: color, height: 1.1)),
    );
  }
}
