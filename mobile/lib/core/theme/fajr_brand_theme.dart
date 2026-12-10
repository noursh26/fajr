import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Official Fajr Men Visual Identity Tokens (`Fajr-Brand-Kit/brand-tokens.json`)
class FajrColors {
  static const Color night = Color(0xFF15242F); // ليل الفجر
  static const Color slate = Color(0xFF263D4A); // زرقة الحجر
  static const Color dusk = Color(0xFF4F6979); // أفق الفجر
  static const Color amber = Color(0xFFF4BB70); // دفء الباب (Primary Action)
  static const Color ivory = Color(0xFFFFF2D8); // عاجي الفجر (Text on Dark)
  static const Color paper = Color(0xFFF4EAD8); // ورق الفجر
  static const Color mutedOnDark = Color(0xFFBCCECF); // نص ثانوي على الداكن
  static const Color accentOnLight = Color(0xFF95521E);

  // Official Semantic Status Colors (ALWAYS paired with dark #15242F text!)
  static const Color present = Color(0xFFB9DFCD); // تم التسجيل
  static const Color pending = Color(0xFFF4BB70); // قيد المراجعة
  static const Color actionNeeded = Color(0xFFF7D1C6); // بحاجة لإجراء
  static const Color unrecorded = Color(0xFFFFF2D8); // لم يُسجّل بعد
}

class FajrTier {
  final String titleAr;
  final int minDays;
  final int? nextTargetDays;
  final String encouragementAr;

  const FajrTier({
    required this.titleAr,
    required this.minDays,
    required this.nextTargetDays,
    required this.encouragementAr,
  });
}

/// Ethical Youth Gamification Tiers (Octalysis White-Hat + SDT — zero shaming!).
class FajrMotivation {
  static const List<FajrTier> tiers = [
    FajrTier(
      titleAr: 'بداية النور',
      minDays: 0,
      nextTargetDays: 7,
      encouragementAr: 'خطوة مباركة نحو عادة الفجر في المسجد.',
    ),
    FajrTier(
      titleAr: 'رفيق الفجر',
      minDays: 7,
      nextTargetDays: 14,
      encouragementAr: 'أسبوع من الثبات والرفقة الطيبة في الفجر.',
    ),
    FajrTier(
      titleAr: 'نجم الفجر',
      minDays: 14,
      nextTargetDays: 30,
      encouragementAr: 'ثبات رائع يضيء صف الفجر كل صباح.',
    ),
    FajrTier(
      titleAr: 'فارس الفجر',
      minDays: 30,
      nextTargetDays: 60,
      encouragementAr: 'شهر كامل من الهمة العالية والتبكير.',
    ),
    FajrTier(
      titleAr: 'حارس الفجر',
      minDays: 60,
      nextTargetDays: null,
      encouragementAr: 'قدوة راسخة ومصدر إلهام لأهل المسجد.',
    ),
  ];

  static FajrTier tierForDays(int days) {
    for (int i = tiers.length - 1; i >= 0; i--) {
      if (days >= tiers[i].minDays) return tiers[i];
    }
    return tiers.first;
  }

  static double progressInTier(int days) {
    final tier = tierForDays(days);
    final next = tier.nextTargetDays;
    if (next == null) return 1.0;
    final span = math.max(1, next - tier.minDays);
    return ((days - tier.minDays) / span).clamp(0.08, 1.0);
  }
}

class FajrBrandTheme {
  static ThemeData darkTheme() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: FajrColors.night,
      colorScheme: const ColorScheme.dark(
        primary: FajrColors.amber,
        onPrimary: FajrColors.night,
        secondary: FajrColors.present,
        onSecondary: FajrColors.night,
        surface: FajrColors.slate,
        onSurface: FajrColors.ivory,
        error: FajrColors.actionNeeded,
        onError: FajrColors.night,
      ),
      textTheme: base.textTheme.apply(
        fontFamily: 'NotoSansArabic',
        bodyColor: FajrColors.ivory,
        displayColor: FajrColors.ivory,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: FajrColors.night,
        foregroundColor: FajrColors.ivory,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'NotoKufiArabic',
          fontWeight: FontWeight.w700,
          fontSize: 19,
          color: FajrColors.ivory,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: FajrColors.present,
        contentTextStyle: const TextStyle(
          fontFamily: 'NotoSansArabic',
          fontWeight: FontWeight.w700,
          color: FajrColors.night,
          fontSize: 13.5,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: FajrColors.slate,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: const TextStyle(
          fontFamily: 'NotoKufiArabic',
          fontWeight: FontWeight.w700,
          fontSize: 18,
          color: FajrColors.ivory,
        ),
        contentTextStyle: const TextStyle(
          fontFamily: 'NotoSansArabic',
          fontSize: 14,
          color: FajrColors.mutedOnDark,
        ),
      ),
    );
  }
}

/// Official Brand Pill Badge (always dark #15242F ink on soft semantic fill).
class FajrStatusPill extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final IconData? icon;

  const FajrStatusPill({
    super.key,
    required this.label,
    required this.backgroundColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(50),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: FajrColors.night),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'NotoSansArabic',
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: FajrColors.night,
            ),
          ),
        ],
      ),
    );
  }
}

/// Apple-HIG Tactile Press Wrapper (immediate squish + crisp haptic tap).
class FajrPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool heavyHaptic;

  const FajrPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.heavyHaptic = false,
  });

  @override
  State<FajrPressScale> createState() => _FajrPressScaleState();
}

class _FajrPressScaleState extends State<FajrPressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _pressed = true),
      onTapUp: widget.onTap == null ? null : (_) => setState(() => _pressed = false),
      onTapCancel: widget.onTap == null ? null : () => setState(() => _pressed = false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.heavyHaptic) {
                HapticFeedback.mediumImpact();
              } else {
                HapticFeedback.selectionClick();
              }
              widget.onTap?.call();
            },
      child: AnimatedScale(
        scale: (_pressed && !reduced) ? 0.965 : 1.0,
        duration: _pressed ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Apple-Fitness-Inspired Animated Dawn Commitment Ring (Zeigarnik visual closure).
class DawnCommitmentRing extends StatelessWidget {
  final double progress;
  final double size;
  final String centerLabel;
  final String centerSublabel;
  final bool completedToday;

  const DawnCommitmentRing({
    super.key,
    required this.progress,
    this.size = 92,
    required this.centerLabel,
    required this.centerSublabel,
    this.completedToday = false,
  });

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: reduced ? progress : 0, end: progress),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 680),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        return SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _DawnRingPainter(
              progress: value,
              activeColor: completedToday ? FajrColors.present : FajrColors.amber,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerLabel,
                    style: const TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: FajrColors.ivory,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    centerSublabel,
                    style: const TextStyle(
                      fontFamily: 'NotoSansArabic',
                      fontSize: 10,
                      color: FajrColors.mutedOnDark,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DawnRingPainter extends CustomPainter {
  final double progress;
  final Color activeColor;

  _DawnRingPainter({required this.progress, required this.activeColor});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.095;
    final rect = Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);

    final trackPaint = Paint()
      ..color = FajrColors.ivory.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _DawnRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.activeColor != activeColor;
}

/// One-Shot Celebratory Dawn Rays Burst (fires once upon check-in success!).
class DawnCelebrationBurst extends StatefulWidget {
  final Widget child;
  const DawnCelebrationBurst({super.key, required this.child});

  @override
  State<DawnCelebrationBurst> createState() => _DawnCelebrationBurstState();
}

class _DawnCelebrationBurstState extends State<DawnCelebrationBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        return CustomPaint(
          foregroundPainter: _BurstPainter(_ctrl.value),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

class _BurstPainter extends CustomPainter {
  final double t;
  _BurstPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final center = Offset(size.width / 2, size.height * 0.28);
    final ease = Curves.easeOutCubic.transform(t);
    final fade = (1.0 - t).clamp(0.0, 1.0);
    const rays = 14;

    for (int i = 0; i < rays; i++) {
      final angle = (math.pi * 2 * i) / rays;
      final inner = 26 + ease * 42;
      final outer = 34 + ease * 72;
      final p1 = Offset(
        center.dx + math.cos(angle) * inner,
        center.dy + math.sin(angle) * inner,
      );
      final p2 = Offset(
        center.dx + math.cos(angle) * outer,
        center.dy + math.sin(angle) * outer,
      );
      final paint = Paint()
        ..color = (i.isEven ? FajrColors.amber : FajrColors.present)
            .withValues(alpha: fade * 0.85)
        ..strokeWidth = i.isEven ? 3.2 : 2.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BurstPainter oldDelegate) => oldDelegate.t != t;
}
