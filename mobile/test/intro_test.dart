import 'package:fajr_mobile/app/app.dart';
import 'package:fajr_mobile/features/intro/fajr_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

void main() {
  testWidgets('launch intro plays, flies through the door, then hands over to the app', (tester) async {
    setPhone(tester, reduceMotion: false);
    await tester.pumpWidget(FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
    expect(find.byType(FajrIntro), findsOneWidget);
    // Every frame of the opening paints without throwing.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    await tester.pump(FajrIntro.exitDuration + const Duration(milliseconds: 100));
    await settle(tester);
    expect(find.byType(FajrIntro), findsNothing);
    expect(find.text('رجال الفجر'), findsWidgets); // welcome screen underneath
    await unmount(tester);
  });

  testWidgets('tapping skips the opening', (tester) async {
    setPhone(tester, reduceMotion: false);
    await tester.pumpWidget(FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(FajrIntro));
    await tester.pump();
    await tester.pump(FajrIntro.exitDuration + const Duration(milliseconds: 100));
    await settle(tester);
    expect(find.byType(FajrIntro), findsNothing);
    await unmount(tester);
  });

  testWidgets('reduce-motion users go straight in', (tester) async {
    setPhone(tester);
    await tester.pumpWidget(FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
    await tester.pump();
    expect(find.byType(FajrIntro), findsNothing);
    await unmount(tester);
  });
}
