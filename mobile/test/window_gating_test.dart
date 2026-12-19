import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/features/home/today_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:fajr_mobile/app/app.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

FakeBackend _closed() {
  final next = DateTime.now().add(const Duration(hours: 10));
  return FakeBackend(scheduleOverride: [
    FajrDayWindow(
      fajrDate: next.toIso8601String().substring(0, 10),
      adhanUtcMs: next.millisecondsSinceEpoch,
      iqamahUtcMs: next.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
      windowClosesUtcMs: next.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
    ),
  ]);
}

void main() {
  testWidgets('outside the window: no check-in button, no QR, no friend check-in — not even for a moment at launch', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await tester
        .pumpWidget(FajrApp(services: fakeServices(backend: _closed(), engine: engine, session: demoSession), restoreSession: false));
    // Every frame from the very first one is checked, not only the settled screen.
    for (var i = 0; i < 20; i++) {
      expect(find.text('تحقق الآن'), findsNothing);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);
    expect(find.text('تحقق الآن'), findsNothing);
    expect(find.text('رمز QR'), findsNothing);
    expect(find.text('سجّل لصديق'), findsNothing);
    expect(engine.calls, isNot(contains('probe')));
    await unmount(tester);
  });

  testWidgets('with no prayer times on the phone nothing opens', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: FakeBackend(scheduleOverride: const []), engine: engine, session: demoSession));
    await settle(tester);
    expect(find.text('تحقق الآن'), findsNothing);
    expect(find.text('التسجيل غير متاح الآن'), findsOneWidget);
    expect(find.text('رمز QR'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a new Fajr window releases yesterday’s receipt with the screen still open', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..todayState = const TodayCheckinState(status: TodayCheckinStatus.approved);
    var now = DateTime(2026, 12, 14, 5, 5);
    FajrDayWindow window(DateTime date) => FajrDayWindow(
          fajrDate: date.toIso8601String().substring(0, 10),
          adhanUtcMs: date.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
          iqamahUtcMs: date.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
          windowClosesUtcMs: date.add(const Duration(minutes: 25)).millisecondsSinceEpoch,
        );
    final tomorrow = now.add(const Duration(days: 1));
    final backend = FakeBackend(scheduleOverride: [window(now), window(tomorrow)])..failPoints = true;
    final services = fakeServices(backend: backend, engine: engine, session: demoSession);
    await pumpScreen(tester, services, Scaffold(body: TodayScreen(now: () => now)));
    expect(find.text('تم اعتماد حضورك!'), findsOneWidget);
    engine.todayState = TodayCheckinState.none;
    now = tomorrow;
    await settle(tester);
    expect(find.text('تحقق الآن'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('inside the window the actions appear', (tester) async {
    setPhone(tester);
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: FakeEngine(), session: demoSession));
    await settle(tester);
    expect(find.text('تحقق الآن'), findsOneWidget);
    expect(find.text('رمز QR'), findsOneWidget);
    await unmount(tester);
  });
}
