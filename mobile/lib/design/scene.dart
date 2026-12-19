import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Brand photography shipped in `assets/brand/` (shared with the landing page): mosques of
/// Syria from Wikimedia Commons, under the licences listed in [BrandArt.credits].
abstract final class BrandArt {
  /// The Umayyad Mosque's minaret against the night sky (before the window opens).
  static const sanctuary = 'assets/brand/mobile-fajr-sanctuary.webp';

  /// The same courtyard's lit arcade (the window is open).
  static const firstLight = 'assets/brand/first-light-vertical.webp';

  /// The Umayyad Mosque's facade and dome in daylight (attendance approved).
  static const courtyard = 'assets/brand/dawn-courtyard-hero.webp';

  /// Takiyya as-Sulaymaniyya, Damascus (welcome screen).
  static const welcome = 'assets/brand/welcome-tekkiye.webp';

  /// Photographers and licences, shown in the account screen. Keep in step with
  /// `assets/brand/CREDITS.md`.
  static const credits = <PhotoCredit>[
    PhotoCredit('صحن الجامع الأموي عند الفجر، دمشق', 'Arian Zwegers', 'CC BY 2.0'),
    PhotoCredit('واجهة الجامع الأموي، دمشق', 'Vyacheslav Argenberg', 'CC BY 4.0'),
    PhotoCredit('صحن الجامع الأموي، دمشق', 'Dosseman', 'CC BY-SA 4.0'),
    PhotoCredit('التكية السليمانية، دمشق', 'Bernard Gagnon', 'CC BY-SA 3.0'),
    PhotoCredit('جامع خالد بن الوليد ليلاً، حمص', 'Abdulhadi Najjar', 'CC BY-SA 3.0'),
  ];
}

/// One photograph's place, author and licence.
class PhotoCredit {
  final String place;
  final String author;
  final String license;
  const PhotoCredit(this.place, this.author, this.license);
}

/// Where the user is in today's prayer journey. Each phase has its own light:
/// the scene *is* the status, before any text is read.
enum ScenePhase {
  /// Long before the window: deep night blue, stars.
  night,

  /// The window opens soon (< 1h): the horizon starts warming.
  preDawn,

  /// The window is open: full first light, slow light rays.
  open,

  /// Recorded and waiting (offline or for quorum): warm but calm, breathing.
  awaiting,

  /// Approved: golden, lifted.
  approved,

  /// Rejected or missed: desaturated, still.
  missed,

  /// Supervisor test window: open light with a striped "practice" wash.
  test,
}

/// Photographic hero whose tint, light and motion follow [phase].
///
/// * Slow Ken-Burns drift (18s) — only while something is "alive" (open, awaiting, test).
/// * Colour wash cross-fades between phases (600ms) so a state change is *felt*.
/// * Stars twinkle at night; rays sweep when the window is open.
/// Everything freezes on the final frame under reduced motion.
class FajrScene extends StatefulWidget {
  final ScenePhase phase;
  final String image;
  final double height;
  final double radius;
  final Widget? child;

  const FajrScene({
    super.key,
    required this.phase,
    this.image = BrandArt.sanctuary,
    this.height = 220,
    this.radius = Radii.card,
    this.child,
  });

  @override
  State<FajrScene> createState() => _FajrSceneState();
}

class _FajrSceneState extends State<FajrScene> with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(vsync: this, duration: const Duration(seconds: 18));

  bool get _alive => switch (widget.phase) {
        ScenePhase.open || ScenePhase.awaiting || ScenePhase.test || ScenePhase.night || ScenePhase.preDawn => true,
        _ => false,
      };

  void _sync() {
    if (!mounted) return;
    if (Motion.reduced(context) || !_alive) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat(reverse: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(FajrScene old) {
    super.didUpdateWidget(old);
    if (old.phase != widget.phase) _sync();
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  static ({List<Color> wash, double saturation, double brightness}) _look(ScenePhase phase) {
    switch (phase) {
      case ScenePhase.night:
        return (wash: const [Color(0xE60B1622), Color(0x99122334), Color(0xCC0B1622)], saturation: 0.55, brightness: 0.62);
      case ScenePhase.preDawn:
        return (wash: const [Color(0xCC14243A), Color(0x664A3A5C), Color(0xB3A45E3E)], saturation: 0.8, brightness: 0.78);
      case ScenePhase.open:
        return (wash: const [Color(0x33102030), Color(0x00F4BB70), Color(0x99C8742E)], saturation: 1.05, brightness: 1.0);
      case ScenePhase.awaiting:
        return (wash: const [Color(0x8015242F), Color(0x33F4BB70), Color(0x99764C2A)], saturation: 0.9, brightness: 0.9);
      case ScenePhase.approved:
        return (wash: const [Color(0x2215242F), Color(0x22F7D27C), Color(0x8840803F)], saturation: 1.1, brightness: 1.06);
      case ScenePhase.missed:
        return (wash: const [Color(0xB31B232B), Color(0x80303840), Color(0xB31B232B)], saturation: 0.15, brightness: 0.7);
      case ScenePhase.test:
        return (wash: const [Color(0x6615242F), Color(0x22F4BB70), Color(0x996A4CC2)], saturation: 1.0, brightness: 0.95);
    }
  }

  static List<double> _matrix(double s, double b) {
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
    return [
      (sr + s) * b, sg * b, sb * b, 0, 0,
      sr * b, (sg + s) * b, sb * b, 0, 0,
      sr * b, sg * b, (sb + s) * b, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final look = _look(widget.phase);
    final reduced = Motion.reduced(context);
    final dur = reduced ? Duration.zero : const Duration(milliseconds: 650);
    return ClipPath(
      clipper: ShapeBorderClipper(shape: continuous(widget.radius)),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(fit: StackFit.expand, children: [
          // Photograph with drifting scale + colour grade per phase.
          TweenAnimationBuilder<double>(
            tween: Tween(end: look.saturation),
            duration: dur,
            builder: (context, sat, _) => TweenAnimationBuilder<double>(
              tween: Tween(end: look.brightness),
              duration: dur,
              builder: (context, bright, _) => ColorFiltered(
                colorFilter: ColorFilter.matrix(_matrix(sat, bright)),
                child: AnimatedBuilder(
                  animation: _drift,
                  builder: (_, child) {
                    final v = Motion.move.transform(_drift.value);
                    return Transform.scale(
                      scale: 1.04 + 0.06 * v,
                      alignment: Alignment(0.2 - 0.4 * v, -0.2),
                      child: child,
                    );
                  },
                  child: AnimatedSwitcher(
                    duration: reduced ? Duration.zero : const Duration(milliseconds: 900),
                    layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]),
                    child: Image.asset(
                      widget.image,
                      key: ValueKey(widget.image),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF15242F)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Phase wash: cross-fades, so the change of state reads as a change of light.
          AnimatedContainer(
            duration: dur,
            curve: Motion.enter,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: look.wash,
              ),
            ),
          ),
          if (!reduced) _PhaseParticles(phase: widget.phase),
          // Legibility scrim for overlaid text.
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.center,
                colors: [Color(0xB30B1218), Color(0x000B1218)],
              ),
            ),
          ),
          if (widget.child != null) widget.child!,
        ]),
      ),
    );
  }
}

/// Stars at night/pre-dawn, sweeping rays when open/approved, a soft
/// breathing glow while awaiting. Repaint-isolated.
class _PhaseParticles extends StatefulWidget {
  final ScenePhase phase;
  const _PhaseParticles({required this.phase});

  @override
  State<_PhaseParticles> createState() => _PhaseParticlesState();
}

class _PhaseParticlesState extends State<_PhaseParticles> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => CustomPaint(painter: _ParticlePainter(phase: widget.phase, t: _c.value)),
        ),
      ),
    );
  }
}

class _ParticlePainter extends CustomPainter {
  final ScenePhase phase;
  final double t;
  _ParticlePainter({required this.phase, required this.t});

  static final _stars = List.generate(26, (i) {
    final r = math.Random(i * 7919);
    return (x: r.nextDouble(), y: r.nextDouble() * 0.55, s: 0.6 + r.nextDouble() * 1.3, ph: r.nextDouble());
  });

  @override
  void paint(Canvas canvas, Size size) {
    switch (phase) {
      case ScenePhase.night:
      case ScenePhase.preDawn:
        final fade = phase == ScenePhase.preDawn ? 0.5 : 1.0;
        for (final s in _stars) {
          final tw = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(2 * math.pi * (t + s.ph)));
          canvas.drawCircle(
            Offset(s.x * size.width, s.y * size.height),
            s.s,
            Paint()..color = Colors.white.withValues(alpha: 0.75 * tw * fade),
          );
        }
      case ScenePhase.open:
      case ScenePhase.approved:
      case ScenePhase.test:
        final origin = Offset(size.width * 0.5, size.height * 1.05);
        for (var i = 0; i < 5; i++) {
          final a = -math.pi / 2 + (i - 2) * 0.32 + 0.08 * math.sin(2 * math.pi * (t + i / 5));
          final len = size.height * 1.4;
          final path = Path()
            ..moveTo(origin.dx, origin.dy)
            ..lineTo(origin.dx + len * math.cos(a - 0.05), origin.dy + len * math.sin(a - 0.05))
            ..lineTo(origin.dx + len * math.cos(a + 0.05), origin.dy + len * math.sin(a + 0.05))
            ..close();
          final alpha = 0.06 + 0.05 * (0.5 + 0.5 * math.sin(2 * math.pi * (t * 1.3 + i / 5)));
          canvas.drawPath(
            path,
            Paint()
              ..shader = RadialGradient(colors: [
                const Color(0xFFFFE3A8).withValues(alpha: alpha * 2.2),
                const Color(0xFFFFE3A8).withValues(alpha: 0),
              ]).createShader(Rect.fromCircle(center: origin, radius: len)),
          );
        }
      case ScenePhase.awaiting:
        final b = 0.5 + 0.5 * math.sin(2 * math.pi * t);
        canvas.drawCircle(
          Offset(size.width * 0.5, size.height * 0.85),
          size.width * (0.45 + 0.05 * b),
          Paint()
            ..shader = RadialGradient(colors: [
              const Color(0xFFF4BB70).withValues(alpha: 0.18 + 0.12 * b),
              const Color(0x00F4BB70),
            ]).createShader(Rect.fromCircle(center: Offset(size.width * 0.5, size.height * 0.85), radius: size.width * 0.5)),
        );
      case ScenePhase.missed:
        break;
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter old) => old.t != t || old.phase != phase;
}

/// Every check-in state has its own glyph *and its own motion*, so the motion
/// itself communicates what is happening:
///
/// | state          | motion meaning                                            |
/// |----------------|-----------------------------------------------------------|
/// | searching      | radar rings expanding — "looking around you"              |
/// | bluetoothOff   | slashed icon, slow blink — "blocked, needs you"           |
/// | peerNeeded     | QR brackets closing in — "aim at a friend's code"         |
/// | face           | scan line sweeping — "about to look at you"               |
/// | sealing        | arc closing around a lock — "signing & saving"            |
/// | savedLocal     | cloud bobbing with rising dots — "waiting to upload"      |
/// | awaitingQuorum | peers orbiting into a ring — "others must confirm"        |
/// | approved       | disc fills, tick draws itself, one ripple — "done"        |
/// | rejected       | cross draws, single shake — "not accepted"                |
enum GlyphState { searching, bluetoothOff, peerNeeded, face, sealing, savedLocal, awaitingQuorum, approved, rejected }

class StateGlyph extends StatefulWidget {
  final GlyphState state;
  final double size;
  final Color color;

  const StateGlyph({super.key, required this.state, required this.color, this.size = 96});

  @override
  State<StateGlyph> createState() => _StateGlyphState();
}

class _StateGlyphState extends State<StateGlyph> with TickerProviderStateMixin {
  /// Looping clock for "ongoing" states.
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000));

  /// One-shot clock for "arrival" states (approved / rejected).
  late final AnimationController _once = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  bool get _isOneShot => widget.state == GlyphState.approved || widget.state == GlyphState.rejected;

  void _start() {
    if (Motion.reduced(context)) {
      _loop.value = 0.35;
      _once.value = 1;
      return;
    }
    if (_isOneShot) {
      _loop.stop();
      _once.forward(from: 0);
    } else {
      _once.value = 1;
      _loop.duration = Duration(milliseconds: switch (widget.state) {
        GlyphState.searching => 1800,
        GlyphState.sealing => 1100,
        GlyphState.awaitingQuorum => 3600,
        GlyphState.bluetoothOff => 2400,
        _ => 2000,
      });
      _loop.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _start();
  }

  @override
  void didUpdateWidget(StateGlyph old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) _start();
  }

  @override
  void dispose() {
    _loop.dispose();
    _once.dispose();
    super.dispose();
  }

  String get _semantic => switch (widget.state) {
        GlyphState.searching => 'جارٍ البحث عن المصلين حولك',
        GlyphState.bluetoothOff => 'البلوتوث متوقف',
        GlyphState.peerNeeded => 'امسح رمز صديق',
        GlyphState.face => 'جاهز لمسح الوجه',
        GlyphState.sealing => 'جارٍ توقيع التسجيل وحفظه',
        GlyphState.savedLocal => 'محفوظ على الهاتف بانتظار الرفع',
        GlyphState.awaitingQuorum => 'بانتظار تأكيد المصلين',
        GlyphState.approved => 'تم الاعتماد',
        GlyphState.rejected => 'لم يُعتمد',
      };

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Semantics(
      label: _semantic,
      liveRegion: true,
      child: SizedBox.square(
        dimension: widget.size,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: Listenable.merge([_loop, _once]),
            builder: (_, __) => CustomPaint(
              painter: _GlyphPainter(
                state: widget.state,
                loop: _loop.value,
                once: _once.value,
                color: widget.color,
                ink: p.background,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  final GlyphState state;
  final double loop;
  final double once;
  final Color color;
  final Color ink;

  _GlyphPainter({required this.state, required this.loop, required this.once, required this.color, required this.ink});

  Paint _stroke(double w, [double a = 1]) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = color.withValues(alpha: a);

  Paint _fill([double a = 1]) => Paint()..color = color.withValues(alpha: a);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final k = r / 48;

    switch (state) {
      case GlyphState.searching:
        for (var i = 0; i < 3; i++) {
          final v = (loop + i / 3) % 1;
          canvas.drawCircle(c, r * (0.3 + 0.7 * v), _stroke(2 * k, 1 - v));
        }
        canvas.drawCircle(c, r * 0.34, _fill());
        _bt(canvas, c, r * 0.34, ink, slash: false);

      case GlyphState.bluetoothOff:
        canvas.drawCircle(c, r * 0.8, _fill(0.14));
        final blink = 0.55 + 0.45 * (0.5 + 0.5 * math.cos(2 * math.pi * loop));
        _bt(canvas, c, r * 0.6, color.withValues(alpha: blink), slash: true);

      case GlyphState.peerNeeded:
        canvas.drawCircle(c, r * 0.86, _fill(0.12));
        final squeeze = 0.08 * (0.5 + 0.5 * math.sin(2 * math.pi * loop));
        final h = r * (0.52 - squeeze);
        final arm = r * 0.2;
        final pp = _stroke(3.2 * k);
        for (final sx in [-1.0, 1.0]) {
          for (final sy in [-1.0, 1.0]) {
            final corner = c + Offset(sx * h, sy * h);
            canvas.drawLine(corner, corner + Offset(-sx * arm, 0), pp);
            canvas.drawLine(corner, corner + Offset(0, -sy * arm), pp);
          }
        }
        // QR "modules"
        final m = r * 0.11;
        for (final o in const [Offset(-1, -1), Offset(1, -1), Offset(-1, 1), Offset(0.2, 0.3)]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromCenter(center: c + o * r * 0.2, width: m, height: m), Radius.circular(m * 0.25)),
            _fill(0.9),
          );
        }

      case GlyphState.face:
        canvas.drawCircle(c, r * 0.86, _fill(0.12));
        final face = Rect.fromCenter(center: c, width: r * 0.92, height: r * 1.12);
        canvas.drawOval(face, _stroke(3 * k));
        canvas.drawCircle(c + Offset(-r * 0.17, -r * 0.1), 2.6 * k, _fill());
        canvas.drawCircle(c + Offset(r * 0.17, -r * 0.1), 2.6 * k, _fill());
        canvas.drawArc(Rect.fromCenter(center: c + Offset(0, r * 0.12), width: r * 0.36, height: r * 0.22), 0.2, math.pi - 0.4, false, _stroke(2.6 * k));
        final y = face.top + face.height * (0.5 + 0.5 * math.sin(2 * math.pi * loop));
        canvas.save();
        canvas.clipPath(Path()..addOval(face.inflate(4 * k)));
        canvas.drawRect(
          Rect.fromLTRB(face.left - 6 * k, y - 10 * k, face.right + 6 * k, y + 1.5 * k),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.55)],
            ).createShader(Rect.fromLTRB(0, y - 10 * k, 1, y + 1.5 * k)),
        );
        canvas.restore();

      case GlyphState.sealing:
        canvas.drawCircle(c, r * 0.8, _stroke(4 * k, 0.16));
        final sweep = 2 * math.pi * Motion.move.transform(loop);
        canvas.drawArc(Rect.fromCircle(center: c, radius: r * 0.8), -math.pi / 2 + loop * math.pi, math.max(0.3, sweep * 0.75), false, _stroke(4 * k));
        _lock(canvas, c, r * 0.36);

      case GlyphState.savedLocal:
        canvas.drawCircle(c, r * 0.86, _fill(0.12));
        final bob = -3 * k * math.sin(2 * math.pi * loop);
        _cloud(canvas, c + Offset(0, bob - r * 0.05), r * 0.5);
        for (var i = 0; i < 3; i++) {
          final v = (loop + i / 3) % 1;
          canvas.drawCircle(c + Offset(0, r * 0.55 - v * r * 0.4 + bob), 2.4 * k, _fill(math.sin(math.pi * v)));
        }

      case GlyphState.awaitingQuorum:
        canvas.drawCircle(c, r * 0.62, _stroke(1.5 * k, 0.25));
        canvas.drawCircle(c, r * 0.24, _fill());
        const peers = 5;
        for (var i = 0; i < peers; i++) {
          // Peers drift in from outside and settle onto the ring, then the cycle restarts.
          final settle = Motion.enter.transform(((loop * 1.6) - i * 0.12).clamp(0.0, 1.0));
          final a = 2 * math.pi * (i / peers) + loop * 2 * math.pi * 0.25;
          final rad = r * (0.95 - 0.33 * settle);
          canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * rad, (4.5 - settle) * k, _fill(0.35 + 0.65 * settle));
        }
        final hg = r * 0.12;
        final ip = Paint()..color = ink;
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - hg, c.dy - hg)
            ..lineTo(c.dx + hg, c.dy - hg)
            ..lineTo(c.dx - hg, c.dy + hg)
            ..lineTo(c.dx + hg, c.dy + hg)
            ..close(),
          ip,
        );

      case GlyphState.approved:
        final fill = Motion.enter.transform((once / 0.45).clamp(0.0, 1.0));
        final tick = Motion.enter.transform(((once - 0.3) / 0.45).clamp(0.0, 1.0));
        final ripple = ((once - 0.45) / 0.55).clamp(0.0, 1.0);
        if (ripple > 0 && ripple < 1) canvas.drawCircle(c, r * (0.62 + 0.38 * ripple), _stroke(3 * k, 1 - ripple));
        canvas.drawCircle(c, r * 0.62 * (0.6 + 0.4 * Curves.easeOutBack.transform(fill)), _fill(fill));
        final path = Path()
          ..moveTo(c.dx - r * 0.26, c.dy + r * 0.02)
          ..lineTo(c.dx - r * 0.06, c.dy + r * 0.22)
          ..lineTo(c.dx + r * 0.3, c.dy - r * 0.18);
        _drawPartial(canvas, path, tick, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6 * k
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = ink);

      case GlyphState.rejected:
        final shake = once < 0.6 ? math.sin(once / 0.6 * math.pi * 5) * (1 - once / 0.6) * 6 * k : 0.0;
        final cc = c + Offset(shake, 0);
        canvas.drawCircle(cc, r * 0.62, _fill(0.18));
        final draw = Motion.enter.transform(once.clamp(0.0, 1.0));
        final s = r * 0.22;
        final pp = _stroke(5 * k);
        _drawPartial(canvas, Path()..moveTo(cc.dx - s, cc.dy - s)..lineTo(cc.dx + s, cc.dy + s), (draw * 2).clamp(0.0, 1.0), pp);
        _drawPartial(canvas, Path()..moveTo(cc.dx + s, cc.dy - s)..lineTo(cc.dx - s, cc.dy + s), (draw * 2 - 1).clamp(0.0, 1.0), pp);
    }
  }

  void _drawPartial(Canvas canvas, Path path, double t, Paint paint) {
    if (t <= 0) return;
    for (final m in path.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * t), paint);
    }
  }

  void _bt(Canvas canvas, Offset c, double r, Color col, {required bool slash}) {
    final pp = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.14
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = col;
    final h = r * 0.55, w = r * 0.28;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - w, c.dy - h * 0.5)
        ..lineTo(c.dx + w, c.dy + h * 0.5)
        ..lineTo(c.dx, c.dy + h)
        ..lineTo(c.dx, c.dy - h)
        ..lineTo(c.dx + w, c.dy - h * 0.5)
        ..lineTo(c.dx - w, c.dy + h * 0.5),
      pp,
    );
    if (slash) canvas.drawLine(c + Offset(-r * 0.7, -r * 0.7), c + Offset(r * 0.7, r * 0.7), pp..strokeWidth = r * 0.12);
  }

  void _lock(Canvas canvas, Offset c, double r) {
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: c + Offset(0, r * 0.25), width: r * 1.3, height: r), Radius.circular(r * 0.2));
    canvas.drawRRect(body, _fill());
    canvas.drawArc(Rect.fromCenter(center: c + Offset(0, -r * 0.25), width: r * 0.8, height: r * 0.9), math.pi, math.pi, false, _stroke(r * 0.16));
    canvas.drawCircle(c + Offset(0, r * 0.22), r * 0.12, Paint()..color = ink);
  }

  void _cloud(Canvas canvas, Offset c, double r) {
    final p = _fill();
    canvas.drawCircle(c + Offset(-r * 0.45, r * 0.1), r * 0.38, p);
    canvas.drawCircle(c + Offset(r * 0.05, -r * 0.15), r * 0.52, p);
    canvas.drawCircle(c + Offset(r * 0.52, r * 0.12), r * 0.34, p);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(c.dx - r * 0.82, c.dy + r * 0.05, c.dx + r * 0.85, c.dy + r * 0.46), Radius.circular(r * 0.2)), p);
    final a = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.13
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = ink;
    canvas.drawLine(c + Offset(0, r * 0.32), c + Offset(0, -r * 0.12), a);
    canvas.drawPath(Path()..moveTo(c.dx - r * 0.18, c.dy + r * 0.04)..lineTo(c.dx, c.dy - r * 0.14)..lineTo(c.dx + r * 0.18, c.dy + r * 0.04), a);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.loop != loop || old.once != once || old.state != state || old.color != color;
}
