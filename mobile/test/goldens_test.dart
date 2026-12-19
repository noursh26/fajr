// Goldens are rendered with Windows font rasterisation (and a Segoe UI stand-in
// for Roboto), so pixel comparisons only hold on Windows. Other platforms (CI on
// Linux) skip this file; the flow tests still exercise every screen there.
@Tags(['golden'])
@TestOn('windows')
library;

import 'package:fajr_mobile/core/ai/liveness.dart';
import 'package:fajr_mobile/design/scene.dart';
import 'package:fajr_mobile/features/account/account_screen.dart';
import 'package:fajr_mobile/features/auth/login_screen.dart';
import 'package:fajr_mobile/features/auth/register_flow.dart';
import 'package:fajr_mobile/features/face/face_scan_screen.dart';
import 'package:fajr_mobile/features/home/today_screen.dart';
import 'package:fajr_mobile/features/leaderboard/leaderboard_screen.dart';
import 'package:fajr_mobile/features/points/points_screen.dart';
import 'package:fajr_mobile/features/supervisor/supervisor_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

/// Run `flutter test --update-goldens --tags golden` to regenerate.
void main() {
  setUpAll(loadAppFonts);

  for (final b in Brightness.values) {
    final tag = b.name;

    testWidgets('welcome $tag', (tester) async {
      setPhone(tester, brightness: b);
      await tester.pumpWidget(const SizedBox());
      final context = tester.element(find.byType(SizedBox));
      final photo = AssetImage(b == Brightness.dark ? BrandArt.sanctuary : BrandArt.welcome);
      // The dark welcome and Today share a photo. Keep preloading local to this test.
      addTearDown(() async {
        await photo.evict();
      });
      await tester.runAsync(() => precacheImage(photo, context));
      await pumpApp(tester, fakeServices());
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/welcome_$tag.png'));
      await unmount(tester);
    });

    testWidgets('today $tag', (tester) async {
      setPhone(tester, brightness: b);
      await tester.pumpWidget(const SizedBox());
      final context = tester.element(find.byType(SizedBox));
      const photo = AssetImage(BrandArt.sanctuary);
      await tester.runAsync(() => precacheImage(photo, context));
      addTearDown(() async {
        await photo.evict();
      });
      await pumpScreen(
          tester, fakeServices(session: demoSession), Scaffold(body: TodayScreen(now: () => DateTime(2026, 12, 11, 4, 40))),
          brightness: b);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/today_$tag.png'));
      await unmount(tester);
    });

    testWidgets('points $tag', (tester) async {
      setPhone(tester, brightness: b);
      await pumpScreen(
          tester, fakeServices(session: demoSession), Scaffold(body: PointsScreen(today: DateTime(2026, 12, 11))),
          brightness: b);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/points_$tag.png'));
      await unmount(tester);
    });

    testWidgets('leaderboard $tag', (tester) async {
      setPhone(tester, brightness: b);
      await pumpScreen(tester, fakeServices(session: demoSession), const Scaffold(body: LeaderboardScreen()), brightness: b);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/leaderboard_$tag.png'));
      await unmount(tester);
    });

    testWidgets('supervisor $tag', (tester) async {
      setPhone(tester, brightness: b);
      await pumpScreen(tester, fakeServices(session: supervisorSession), const Scaffold(body: SupervisorScreen()),
          brightness: b);
      expect(find.text('تسجيل الطلاب'), findsOneWidget);
      await settle(tester);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/supervisor_$tag.png'));
      await unmount(tester);
    });

    testWidgets('account $tag', (tester) async {
      setPhone(tester, brightness: b);
      await pumpScreen(tester, fakeServices(session: demoSession), const Scaffold(body: AccountScreen()), brightness: b);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/account_$tag.png'));
      await unmount(tester);
    });
  }

  testWidgets('register name step', (tester) async {
    setPhone(tester);
    await pumpScreen(tester, fakeServices(), const RegisterFlow());
    await tester.enterText(find.byType(TextField).first, 'محمد أحمد');
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/register_name.png'));
    await unmount(tester);
  });

  testWidgets('login PIN step', (tester) async {
    setPhone(tester, brightness: Brightness.dark);
    await pumpScreen(tester, fakeServices(), const LoginScreen(), brightness: Brightness.dark);
    await tester.enterText(find.byType(TextField).first, 'mohammad.a.4821');
    await tester.tap(find.text('التالي'));
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/login_pin.png'));
    await unmount(tester);
  });

  // The guided face scan in its key states.
  final states = <String, LivenessChallenge Function()>{
    'center': () => LivenessChallenge(
        steps: const [LivenessStep.center, LivenessStep.turnLeft, LivenessStep.turnRight, LivenessStep.blink]),
    'too_far': () => LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.blink])
      ..onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.1)),
    'turn_left': () {
      final c = LivenessChallenge(
          steps: const [LivenessStep.center, LivenessStep.turnLeft, LivenessStep.turnRight, LivenessStep.blink]);
      for (var i = 0; i < 4; i++) {
        c.onFrame(const FaceObservation(
            faceCount: 1,
            widthFraction: 0.45,
            centerX: 0.5,
            centerY: 0.5,
            leftEyeOpen: 0.9,
            rightEyeOpen: 0.9,
            descriptor: [1, 0]));
      }
      c.onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.45, centerX: 0.5, centerY: 0.5, yawAbs: 10, turn: -0.3));
      return c;
    },
    'blink': () {
      final c = LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.blink]);
      for (var i = 0; i < 4; i++) {
        c.onFrame(const FaceObservation(
            faceCount: 1,
            widthFraction: 0.45,
            centerX: 0.5,
            centerY: 0.5,
            leftEyeOpen: 0.9,
            rightEyeOpen: 0.9,
            descriptor: [1, 0]));
      }
      return c;
    },
  };
  for (final e in states.entries) {
    testWidgets('face scan ${e.key}', (tester) async {
      setPhone(tester);
      await pumpScreen(
        tester,
        fakeServices(),
        FaceScanView(
            title: 'تسجيل وجهك',
            challenge: e.value(),
            preview: const ColoredBox(color: Color(0xFF3A4A5C)),
            onClose: () {},
            onRetry: () {}),
      );
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/face_${e.key}.png'));
      await unmount(tester);
    });
  }
}
