import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../design/tokens.dart';

/// The intro and the welcome screen share a mark and its final layout.
class DawnSymbol extends StatelessWidget {
  const DawnSymbol({super.key, required this.progress});
  final double progress;
  static double top(double h) => h * .38;
  static double extent(double h) => (h * .07).clamp(39.0, 64.0);

  @override
  Widget build(BuildContext context) {
    final palette = FajrPalette.of(context);
    return ExcludeSemantics(
      child: CustomPaint(painter: _BrandPainter(palette.label, palette.accentText, progress)),
    );
  }
}

class FajrIntro extends StatefulWidget {
  final bool ready;
  final bool toWelcome;
  final GlobalKey markKey;
  final VoidCallback onDone;
  const FajrIntro(
      {super.key, required this.ready, required this.toWelcome, required this.markKey, required this.onDone});
  static const introDuration = Duration(milliseconds: 280);
  static const exitDuration = Duration(milliseconds: 850);
  static const initialSize = 114.0;
  static const background = Color(0xFF15242F);
  @override
  State<FajrIntro> createState() => _FajrIntroState();
}

class _FajrIntroState extends State<FajrIntro> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: FajrIntro.exitDuration);
  late final Timer _hold;
  @override
  void initState() {
    super.initState();
    _hold = Timer(FajrIntro.introDuration, () {
      if (widget.ready) _c.forward();
    });
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
  }

  @override
  void didUpdateWidget(FajrIntro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && !oldWidget.ready && !_hold.isActive) _c.forward();
  }

  @override
  void dispose() {
    _hold.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!widget.ready) return;
          _hold.cancel();
          _c.value = 1;
        },
        child: LayoutBuilder(
            builder: (context, box) => AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) {
                    final h = box.maxHeight;
                    final t = const Cubic(.33, 0, .14, 1).transform(_c.value);
                    final bg = const Interval(.4, 1, curve: Curves.easeInOut).transform(_c.value);
                    final end = DawnSymbol.extent(h);
                    final size = FajrIntro.initialSize + (end - FajrIntro.initialSize) * t;
                    final center = h * .5 + (DawnSymbol.top(h) + end / 2 - h * .5) * t;
                    return Stack(fit: StackFit.expand, children: [
                      ColoredBox(color: FajrIntro.background.withValues(alpha: 1 - bg)),
                      Positioned(
                          top: center - size / 2,
                          left: (box.maxWidth - size) / 2,
                          width: size,
                          height: size,
                          child: Opacity(
                              opacity: widget.toWelcome ? 1 : 1 - bg,
                              child: DawnSymbol(key: widget.markKey, progress: widget.toWelcome ? bg : 0))),
                    ]);
                  },
                )),
      );
}

class _BrandPainter extends CustomPainter {
  final Color arch, figure;
  final double progress;
  const _BrandPainter(this.arch, this.figure, this.progress);

  // Changing the whole arch from cream to navy at once makes it disappear
  // halfway through the background fade. Sweep the new ink down the mark.
  Paint _ink(Color start, Color end) {
    if (progress == 0) return Paint()..color = start;
    if (progress == 1) return Paint()..color = end;
    final edge = progress * 1.2;
    return Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [end, start],
        stops: [(edge - .2).clamp(0.0, 1.0), edge.clamp(0.0, 1.0)],
      ).createShader(const Rect.fromLTRB(100, 89, 528, _Logo.ground));
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / _Logo.height);
    canvas.translate(-_Logo.center.dx, -_Logo.center.dy);
    canvas.drawPath(_Logo.figure, _ink(const Color(0xffF4BB70), figure));
    canvas.drawPath(
        _Logo.arch,
        _ink(const Color(0xffFFF2DD), arch)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _Logo.stroke
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_BrandPainter old) => progress != old.progress || arch != old.arch || figure != old.figure;
}

abstract final class _Logo {
  static const center = Offset(314, 312);
  static const height = 430.0;
  static const stroke = 74.0;
  static const ground = 514.0;

  /// The finished arch as one line (clean apex).
  static final Path arch = Path()
    ..moveTo(150, ground)
    ..lineTo(150, 322)
    ..cubicTo(150, 228, 250, 168, 314, 127)
    ..cubicTo(378, 168, 478, 228, 478, 322)
    ..lineTo(478, ground);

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
