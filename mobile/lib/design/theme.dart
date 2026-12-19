import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/services.dart';

import 'tokens.dart';

/// Type scale (Apple text styles, in logical points). Max 2 weights: 400 & 700.
class FajrType {
  static const String body = 'NotoSansArabic';
  static const String display = 'NotoKufiArabic';

  /// The Arabic fonts carry no Latin letters and few symbols (+ ( ) @ —). Kufi lacks
  /// even ':'. Missing glyphs come from the body font first, then the system font.
  static const List<String> fallback = [body, 'Roboto'];

  static TextTheme textTheme(FajrPalette p) => TextTheme(
        // Large title
        displaySmall: TextStyle(fontFamily: display, fontFamilyFallback: fallback, fontSize: 29, fontWeight: FontWeight.w700, height: 1.45, color: p.label),
        // Title 1 / 2
        headlineMedium: TextStyle(fontFamily: display, fontFamilyFallback: fallback, fontSize: 26, fontWeight: FontWeight.w700, height: 1.3, color: p.label),
        headlineSmall: TextStyle(fontFamily: display, fontFamilyFallback: fallback, fontSize: 20, fontWeight: FontWeight.w700, height: 1.45, color: p.label),
        // Headline
        titleLarge: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 22, fontWeight: FontWeight.w700, height: 1.35, color: p.label),
        titleMedium: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 17, fontWeight: FontWeight.w700, height: 1.4, color: p.label),
        titleSmall: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 15, fontWeight: FontWeight.w700, height: 1.4, color: p.label),
        // Body / callout
        bodyLarge: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 17, fontWeight: FontWeight.w400, height: 1.55, color: p.label),
        bodyMedium: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 15, fontWeight: FontWeight.w400, height: 1.55, color: p.secondaryLabel),
        // Footnote / caption
        bodySmall: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 13, fontWeight: FontWeight.w400, height: 1.5, color: p.secondaryLabel),
        labelLarge: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 17, fontWeight: FontWeight.w700, height: 1.2),
        labelMedium: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 13, fontWeight: FontWeight.w700, height: 1.2, color: p.secondaryLabel),
        labelSmall: TextStyle(fontFamily: body, fontFamilyFallback: fallback, fontSize: 12, fontWeight: FontWeight.w700, height: 1.2, color: p.secondaryLabel, letterSpacing: 0),
      );
}

class FajrTheme {
  static ThemeData build(Brightness brightness) {
    final p = brightness == Brightness.dark ? FajrPalette.dark : FajrPalette.light;
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: FajrType.body,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
    );
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: p.onAccent,
      secondary: p.success,
      onSecondary: brightness == Brightness.dark ? p.onAccent : Colors.white,
      surface: p.surface,
      onSurface: p.label,
      error: p.danger,
      onError: brightness == Brightness.dark ? p.onAccent : Colors.white,
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      extensions: [p],
      textTheme: FajrType.textTheme(p),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: p.accentText, minimumSize: const Size(48, 48)),
      ),
      iconTheme: IconThemeData(color: p.label, size: 24),
      dividerTheme: DividerThemeData(color: p.separator, thickness: 0.6, space: 0.6),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: p.label,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        systemOverlayStyle: brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(fontFamily: FajrType.body, fontSize: 17, fontWeight: FontWeight.w700, color: p.label),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: p.label,
        shape: continuous(Radii.tile),
        contentTextStyle: TextStyle(fontFamily: FajrType.body, fontSize: 15, fontWeight: FontWeight.w700, color: p.background),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: continuous(Radii.card),
        titleTextStyle: TextStyle(fontFamily: FajrType.body, fontSize: 17, fontWeight: FontWeight.w700, color: p.label),
        contentTextStyle: TextStyle(fontFamily: FajrType.body, fontSize: 15, color: p.secondaryLabel, height: 1.5),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: p.surface,
        showDragHandle: false,
        shape: const RoundedSuperellipseBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent, linearTrackColor: p.surfaceRaised),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.success : p.surfaceRaised),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      textSelectionTheme: TextSelectionThemeData(cursorColor: p.accentText, selectionColor: p.accentSoft, selectionHandleColor: p.accent),
    );
  }
}
