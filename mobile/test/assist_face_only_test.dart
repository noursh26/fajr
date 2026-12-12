import 'package:flutter/widgets.dart';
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
    expect(find.text('مسح الوجه'), findsNothing);

    // The enrolled friend: face scan only, no PIN pad.
    await tester.tap(find.text('عبدالله سامي'));
    await settle(tester);
    expect(find.byType(PinPad), findsNothing);
    await tester.tap(find.text('مسح الوجه'));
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
    await tester.tap(find.text('مسح الوجه'));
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

  testWidgets('a supervisor can still record a child with no enrolled face', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: supervisorSession));
    await openAssist(tester);
    await settle(tester);
    await tester.tap(find.text('حمزة ماهر'));
    await settle(tester);
    await tester.tap(find.text('مسح الوجه'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.calls, contains('assist:22:face'));
    expect(find.text('حُفظ بانتظار تأكيد مشرف آخر'), findsOneWidget);
    await settle(tester);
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
