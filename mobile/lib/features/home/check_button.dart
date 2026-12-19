import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';
import '../../design/tokens.dart';

/// What the round button in the middle of the circle shows. The button never moves; only its
/// face changes, and each face's motion says what is happening right now.
enum CheckGlyph {
  /// Ready: "تحقق الآن".
  start,

  /// Searching nearby phones: waves leave the Bluetooth mark on both sides.
  bluetooth,

  /// Taking a location fix: a reticle closes in and locks on.
  gps,

  /// Both failed: the button itself becomes "try again".
  retry,
}

class CheckButton extends StatelessWidget {
  final double size;
  final CheckGlyph glyph;
  final VoidCallback? onTap;

  const CheckButton({super.key, required this.size, required this.glyph, this.onTap});

  String get _label => switch (glyph) {
        CheckGlyph.start => 'تحقق الآن',
        CheckGlyph.retry => 'أعد المحاولة',
        CheckGlyph.bluetooth => 'بلوتوث',
        CheckGlyph.gps => 'GPS',
      };

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final busy = glyph == CheckGlyph.bluetooth || glyph == CheckGlyph.gps;
    final bg = glyph == CheckGlyph.retry ? p.danger : p.accent;
    final fg = glyph == CheckGlyph.retry ? Theme.of(context).colorScheme.onError : p.onAccent;
    final icon = size * 0.3;
    final label = Text(
      _label,
      maxLines: 1,
      style: TextStyle(fontFamily: 'NotoSansArabic', fontWeight: FontWeight.w700, fontSize: (size * 0.105).clamp(12.0, 17.0), color: fg, height: 1.2),
    );
    final Widget face = switch (glyph) {
      CheckGlyph.start => Icon(Icons.how_to_reg_rounded, size: icon, color: fg),
      CheckGlyph.retry => Icon(Icons.refresh_rounded, size: icon, color: fg),
      CheckGlyph.bluetooth => _Looping(
          period: const Duration(milliseconds: 1400),
          builder: (t) => CustomPaint(
            painter: _WavesPainter(t: t, color: fg),
            child: Icon(Icons.bluetooth_rounded, size: icon, color: fg),
          ),
        ),
      CheckGlyph.gps => _Looping(
          period: const Duration(milliseconds: 1600),
          builder: (t) => CustomPaint(
            painter: _ReticlePainter(t: t, color: fg),
            child: Icon(Icons.my_location_rounded, size: icon, color: fg),
          ),
        ),
    };

    return Semantics(
      button: true,
      enabled: !busy && onTap != null,
      label: busy ? (glyph == CheckGlyph.bluetooth ? 'نتحقق عبر البلوتوث' : 'نتحقق عبر GPS') : _label,
      child: Pressable(
        onTap: busy ? null : onTap,
        pressedScale: 0.94,
        dimWhenDisabled: false,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: bg,
            boxShadow: [BoxShadow(color: bg.withValues(alpha: 0.35), blurRadius: size * 0.22, offset: Offset(0, size * 0.06))],
          ),
          child: ClipOval(
            child: ExcludeSemantics(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(
                  width: size * 0.62,
                  height: size * 0.42,
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, const Duration(milliseconds: 320)),
                    switchInCurve: Motion.enter,
                    transitionBuilder: (c, a) => FadeTransition(
                      opacity: a,
                      child: ScaleTransition(scale: Tween(begin: 0.84, end: 1.0).animate(a), child: c),
                    ),
                    child: KeyedSubtree(key: ValueKey(glyph), child: Center(child: face)),
                  ),
                ),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.fast),
                  child: KeyedSubtree(key: ValueKey(_label), child: label),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Repeats [builder] with t going 0→1 every [period]; still (t = 0.35) under reduced motion.
class _Looping extends StatefulWidget {
  final Duration period;
  final Widget Function(double t) builder;
  const _Looping({required this.period, required this.builder});

  @override
  State<_Looping> createState() => _LoopingState();
}

class _LoopingState extends State<_Looping> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.period);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.stop();
      _c.value = 0.35;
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
  Widget build(BuildContext context) => AnimatedBuilder(animation: _c, builder: (_, __) => widget.builder(_c.value));
}

/// Radio waves leaving the Bluetooth mark on both sides, as a phone calls to the ones around it.
class _WavesPainter extends CustomPainter {
  final double t;
  final Color color;
  _WavesPainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final base = size.shortestSide * 0.42;
    for (var i = 0; i < 3; i++) {
      final k = (t + i / 3) % 1.0;
      final r = base + k * size.shortestSide * 0.55;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = size.shortestSide * 0.055
        ..color = color.withValues(alpha: (1 - k) * 0.8);
      final rect = Rect.fromCircle(center: c, radius: r);
      canvas.drawArc(rect, -math.pi / 5, 2 * math.pi / 5, false, paint);
      canvas.drawArc(rect, math.pi - math.pi / 5, 2 * math.pi / 5, false, paint);
    }
  }

  @override
  bool shouldRepaint(_WavesPainter o) => o.t != t || o.color != color;
}

/// A reticle that closes in on the location mark and locks (holds), then starts again.
class _ReticlePainter extends CustomPainter {
  final double t;
  final Color color;
  _ReticlePainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final lock = Curves.easeOutCubic.transform((t / 0.6).clamp(0.0, 1.0));
    final r = size.shortestSide * (0.95 - 0.35 * lock);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.shortestSide * 0.05
      ..color = color.withValues(alpha: 0.35 + 0.55 * lock);
    // Four corner brackets of the reticle.
    for (var q = 0; q < 4; q++) {
      final a = math.pi / 4 + q * math.pi / 2;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), a - 0.32, 0.64, false, paint);
    }
    // Locked: one soft pulse.
    if (t > 0.6) {
      final k = (t - 0.6) / 0.4;
      canvas.drawCircle(c, r + k * size.shortestSide * 0.3, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * 0.03
        ..color = color.withValues(alpha: (1 - k) * 0.6));
    }
  }

  @override
  bool shouldRepaint(_ReticlePainter o) => o.t != t || o.color != color;
}
