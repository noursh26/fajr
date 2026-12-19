import 'package:fajr_mobile/design/visuals.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

void main() {
  testWidgets('friend check-in: face only, no codes, friends without a face are disabled', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..done = true;
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await openAssist(tester);
    await settle(tester);

    expect(find.textContaining('الرمز'), findsNothing, reason: 'codes are never shown to regular users');
    expect(find.text('لم يسجّل وجهه بعد'), findsOneWidget);

    // The friend without an enrolled face cannot be picked.
    await tester.tap(find.text('حمزة ماهر'));
    await settle(tester);
    expect(find.text('تأكيد بالوجه'), findsNothing);

    // The enrolled friend: their face is scanned inside the circle — no PIN pad.
    await tester.tap(find.text('عبدالله سامي'));
    await settle(tester);
    expect(find.byType(PinPad), findsNothing);
    await tester.tap(find.text('تأكيد بالوجه'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.calls, contains('assist:21:face'));
    expect(find.text('تم التحقق من وجه عبدالله سامي'), findsOneWidget);
    await settle(tester);
    await unmount(tester);
  });

  testWidgets('a face that is not the friend\'s is refused on the phone and nothing is saved', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()
      ..done = true
      ..peerFaceProblem = 'هذا ليس وجه عبدالله سامي — لم يُسجَّل شيء';
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await openAssist(tester);
    await tester.tap(find.text('عبدالله سامي'));
    await settle(tester);
    await tester.tap(find.text('تأكيد بالوجه'));
    await settle(tester);
    expect(engine.calls.where((c) => c.startsWith('assist:')), isEmpty);
    expect(find.text('هذا ليس وجه عبدالله سامي — لم يُسجَّل شيء'), findsOneWidget);
    expect(find.textContaining('تم التحقق'), findsNothing);
    expect(find.text('جزاك الله خيراً!'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a member who has not checked in themselves cannot vouch for a friend', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await openAssist(tester);
    expect(find.text('سجّل حضورك أنت أولاً'), findsOneWidget);
    expect(find.text('عبدالله سامي'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a supervisor must check in before looking up students', (tester) async {
    setPhone(tester);
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: FakeEngine(), session: supervisorSession));
    await openAssist(tester);
    expect(find.text('سجّل حضورك أنت أولاً'), findsOneWidget);
    expect(find.text('حمزة ماهر'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a present supervisor can record a child with no enrolled face', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..done = true;
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: supervisorSession));
    await openAssist(tester);
    await settle(tester);
    await tester.tap(find.text('حمزة ماهر'));
    await settle(tester);
    await tester.tap(find.text('تأكيد بالوجه'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.calls, contains('assist:22:face'));
    expect(find.text('حُفظ تسجيل الطالب'), findsOneWidget);
    await settle(tester);
    await unmount(tester);
  });
}

Future<void> openAssist(WidgetTester tester) async {
  await tester.tap(find.text('سجّل لصديق'));
  await settle(tester);
}
