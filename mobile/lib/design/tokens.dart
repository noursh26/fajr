import 'package:material_ui/material_ui.dart';

/// Fajr design tokens — Apple-inspired, solid surfaces (no blur / glass so it
/// renders identically on every phone), continuous fully-rounded corners.
///
/// Every colour is defined for the dark ("ليل الفجر") and light ("ضوء الفجر")
/// appearance. Contrast of text on its surface is ≥ 4.5:1 for body text.
@immutable
class FajrPalette extends ThemeExtension<FajrPalette> {
  /// Screen background (grouped background).
  final Color background;

  /// Raised surface: cards, grouped rows, tab bar.
  final Color surface;

  /// Surface inside a surface (inputs, chips, nested tiles).
  final Color surfaceRaised;
  final Color separator;

  /// Primary text. On [surface]: dark 15.8:1, light 13.9:1.
  final Color label;

  /// Secondary text. On [surface]: dark 7.4:1, light 6.2:1.
  final Color secondaryLabel;

  /// Tertiary / placeholder. ≥ 3:1, never for body copy.
  final Color tertiaryLabel;

  /// Brand amber — primary actions (filled), always with [onAccent] text (9.6:1).
  final Color accent;
  final Color onAccent;

  /// Amber used AS text/icons on [surface] (dark 9.1:1, light 5.4:1).
  final Color accentText;
  final Color accentSoft;

  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color info;
  final Color infoSoft;

  /// Soft shadow colour, tinted to the background (never pure black on light).
  final Color shadow;

  const FajrPalette({
    required this.background,
    required this.surface,
    required this.surfaceRaised,
    required this.separator,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.accentSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.info,
    required this.infoSoft,
    required this.shadow,
  });

  static const dark = FajrPalette(
    background: Color(0xFF0A1117),
    surface: Color(0xFF151F28),
    surfaceRaised: Color(0xFF1E2A35),
    separator: Color(0x1FFFF2D8),
    label: Color(0xFFFFF6E6),
    secondaryLabel: Color(0xC4FFF2D8),
    tertiaryLabel: Color(0x70FFF2D8),
    accent: Color(0xFFF4BB70),
    onAccent: Color(0xFF15242F),
    accentText: Color(0xFFF7C886),
    accentSoft: Color(0x29F4BB70),
    success: Color(0xFF7FD8AF),
    successSoft: Color(0x267FD8AF),
    warning: Color(0xFFF4BB70),
    warningSoft: Color(0x26F4BB70),
    danger: Color(0xFFFF8D7E),
    dangerSoft: Color(0x26FF8D7E),
    info: Color(0xFF8FC6FF),
    infoSoft: Color(0x268FC6FF),
    shadow: Color(0x66000000),
  );

  static const light = FajrPalette(
    background: Color(0xFFF3EFE7),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFF6F2EA),
    separator: Color(0x1A15242F),
    label: Color(0xFF15242F),
    secondaryLabel: Color(0xBE15242F),
    tertiaryLabel: Color(0x6615242F),
    accent: Color(0xFFF4BB70),
    onAccent: Color(0xFF15242F),
    accentText: Color(0xFF86450E),
    accentSoft: Color(0x33F4BB70),
    success: Color(0xFF126C4A),
    successSoft: Color(0x1F1E8A5E),
    warning: Color(0xFF85480F),
    warningSoft: Color(0x24F4BB70),
    danger: Color(0xFFAC3325),
    dangerSoft: Color(0x1AC2412E),
    info: Color(0xFF185CA5),
    infoSoft: Color(0x1A2468B8),
    shadow: Color(0x1F3A2A12),
  );

  static FajrPalette of(BuildContext context) =>
      Theme.of(context).extension<FajrPalette>() ?? dark;

  @override
  FajrPalette copyWith() => this;

  @override
  FajrPalette lerp(ThemeExtension<FajrPalette>? other, double t) {
    if (other is! FajrPalette) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return FajrPalette(
      background: l(background, other.background),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      separator: l(separator, other.separator),
      label: l(label, other.label),
      secondaryLabel: l(secondaryLabel, other.secondaryLabel),
      tertiaryLabel: l(tertiaryLabel, other.tertiaryLabel),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      accentText: l(accentText, other.accentText),
      accentSoft: l(accentSoft, other.accentSoft),
      success: l(success, other.success),
      successSoft: l(successSoft, other.successSoft),
      warning: l(warning, other.warning),
      warningSoft: l(warningSoft, other.warningSoft),
      danger: l(danger, other.danger),
      dangerSoft: l(dangerSoft, other.dangerSoft),
      info: l(info, other.info),
      infoSoft: l(infoSoft, other.infoSoft),
      shadow: l(shadow, other.shadow),
    );
  }
}

/// Spacing on a 4/8 grid.
class Gap {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;

  /// Horizontal screen margin (iOS readable inset).
  static const double screen = 20;
}

/// Corner radii — continuous (superellipse) everywhere; controls are full pills.
class Radii {
  static const double card = 24;
  static const double tile = 18;
  static const double field = 18;
  static const double chip = 999;
  static const double sheet = 34;
}

/// Motion tokens. Durations stay under 400ms for UI; springs for physical moments.
class Motion {
  static const fast = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 220);
  static const slow = Duration(milliseconds: 340);
  static const stagger = Duration(milliseconds: 30);

  /// Enter: cubic-bezier(0.22, 1, 0.36, 1)
  static const Curve enter = Cubic(0.22, 1, 0.36, 1);

  /// Move: cubic-bezier(0.25, 1, 0.5, 1)
  static const Curve move = Cubic(0.25, 1, 0.5, 1);

  /// iOS sheet / drawer: cubic-bezier(0.32, 0.72, 0, 1)
  static const Curve drawer = Cubic(0.32, 0.72, 0, 1);

  /// Press feedback.
  static const Curve press = Cubic(0.25, 0.46, 0.45, 0.94);

  /// Gentle overshoot for celebratory pops.
  static const Curve pop = Curves.easeOutBack;

  /// True when the user asked the OS to reduce motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// Duration that collapses to zero under reduced motion.
  /// Under reduced motion the change is effectively instant. 1 ms rather than zero:
  /// `AnimatedSize` asserts when its controller completes inside its own layout.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? const Duration(milliseconds: 1) : d;
}

/// Shape helper: Apple-style continuous corners.
ShapeBorder continuous(double radius, {BorderSide side = BorderSide.none}) =>
    RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(radius),
      side: side,
    );
