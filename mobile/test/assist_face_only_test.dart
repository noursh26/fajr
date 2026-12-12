import 'package:flutter/widgets.dart';
import 'package:fajr_mobile/design/visuals.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

void main() {
  testWidgets('friend check-in: face only, no codes, friends without a face are disabled', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await openAssist(tester);
    await settle(tester);

    expect(find.textContaining('الرمز'), findsNothing, reason: 'codes are never shown to regular users');
    expect(find.text('لم يسجّل وجهه بعد'), findsOneWidget);

    // The friend without an enrolled face cannot be picked.
    await tester.tap(find.text('حمزة ماهر'));
    await settle(tester);
    expect(find.text('مسح الوجه'), findsNothing);

    // The enrolled friend: face scan only, no PIN pad.
    await tester.tap(find.text('عبدالله سامي'));
    await settle(tester);
    expect(find.byType(PinPad), findsNothing);
    await tester.tap(find.text('مسح الوجه'));
    await settle(tester);
    expect(engine.calls, contains('assist:21:face'));
    await unmount(tester);
  });

  testWidgets('a supervisor can still record a child with no enrolled face', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: supervisorSession));
    await openAssist(tester);
    await settle(tester);
    await tester.tap(find.text('حمزة ماهر'));
    await settle(tester);
    await tester.tap(find.text('مسح الوجه'));
    await settle(tester);
    expect(engine.calls, contains('assist:22:face'));
    await unmount(tester);
  });
}

Future<void> openAssist(WidgetTester tester) async {
  await tester.ensureVisible(find.text('سجّل لصديق'));
  await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
  await settle(tester);
  await tester.tap(find.text('سجّل لصديق'));
  await settle(tester);
}
