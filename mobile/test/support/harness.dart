import 'dart:io';

import 'package:fajr_mobile/app/app.dart';
import 'package:fajr_mobile/app/app_scope.dart';
import 'package:fajr_mobile/design/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

bool _fontsLoaded = false;

/// Loads the app's Arabic fonts and the Material icon font so goldens show real text.
Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final file = File(f);
      if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  }

  await load('NotoSansArabic', ['assets/fonts/NotoSansArabic-Regular.ttf', 'assets/fonts/NotoSansArabic-Bold.ttf']);
  await load('NotoKufiArabic', ['assets/fonts/NotoKufiArabic-Bold.ttf']);
  // Stand-in for Android's system font, so Latin letters and symbols render as on a phone.
  // FAJR_NO_SYSTEM_FONTS=1 skips it to reproduce Linux CI, which has no such font.
  if (Platform.environment['FAJR_NO_SYSTEM_FONTS'] != '1') {
    await load('Roboto', ['C:/Windows/Fonts/segoeui.ttf', 'C:/Windows/Fonts/segoeuib.ttf']);
  }
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? 'C:/src/flutter';
  await load('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void setPhone(WidgetTester tester, {Brightness brightness = Brightness.light, bool reduceMotion = true}) {
  tester.view.physicalSize = const Size(1170, 2532); // 390 x 844 @3x
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  });
}

Future<void> pumpApp(WidgetTester tester, AppServices services) async {
  await tester.pumpWidget(FajrApp(services: services, restoreSession: false));
  await settle(tester);
}

/// Wraps a single screen in the app theme (for goldens of sub-screens and sheets).
Future<void> pumpScreen(WidgetTester tester, AppServices services, Widget child, {Brightness brightness = Brightness.light}) async {
  await tester.pumpWidget(AppScope(
    services: services,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      theme: FajrTheme.build(Brightness.light),
      darkTheme: FajrTheme.build(Brightness.dark),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      home: child,
    ),
  ));
  await settle(tester);
}

/// pumpAndSettle that tolerates periodic timers / looping animations.
Future<void> settle(WidgetTester tester, [Duration total = const Duration(milliseconds: 1600)]) async {
  const step = Duration(milliseconds: 100);
  for (var t = Duration.zero; t < total; t += step) {
    await tester.pump(step);
  }
}

Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}
