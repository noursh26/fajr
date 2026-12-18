import 'dart:async';

import 'package:fajr_mobile/app/app.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/features/auth/login_screen.dart';
import 'package:fajr_mobile/features/auth/welcome_screen.dart';
import 'package:fajr_mobile/features/home/today_screen.dart';
import 'package:fajr_mobile/features/intro/fajr_intro.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

class _RestoringBackend extends FakeBackend {
  final result = Completer<UserSession?>();

  @override
  Future<UserSession?> restoreSession() => result.future;
}

void main() {
  testWidgets('the launch mark rises into its permanent slot without being replaced', (tester) async {
    setPhone(tester, reduceMotion: false);
    await tester.pumpWidget(
        FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
    expect(find.byType(FajrIntro), findsOneWidget);
    final original = tester.element(find.byType(DawnSymbol));
    final center = tester.getCenter(find.byType(DawnSymbol));
    await tester.pump(FajrIntro.introDuration);
    await tester.pump(const Duration(milliseconds: 440));
    final moving = tester.getCenter(find.byType(DawnSymbol));
    expect(moving.dy, lessThan(center.dy));
    expect(moving.dx, closeTo(center.dx, .01));
    await tester.pump(FajrIntro.exitDuration - const Duration(milliseconds: 441));
    final beforeLanding = tester.getCenter(find.byType(DawnSymbol));
    await tester.pump(const Duration(milliseconds: 1));
    await settle(tester);
    expect(find.byType(FajrIntro), findsNothing);
    expect(tester.element(find.byType(DawnSymbol)), same(original));
    final landed = tester.getCenter(find.byType(DawnSymbol));
    expect(landed.dy, lessThan(moving.dy));
    expect((beforeLanding - landed).distance, lessThan(.1));
    expect(find.text('رجال الفجر'), findsWidgets); // welcome screen underneath
    await unmount(tester);
  });

  testWidgets('tapping skips the opening', (tester) async {
    setPhone(tester, reduceMotion: false);
    await tester.pumpWidget(
        FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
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
    await tester.pumpWidget(
        FajrApp(services: fakeServices(backend: FakeBackend.openNow()), restoreSession: false, showIntro: true));
    await tester.pump();
    expect(find.byType(FajrIntro), findsNothing);
    expect(find.byType(DawnSymbol), findsOneWidget);
    expect(find.byType(Hero), findsNothing);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: false);
    await tester.pump();
    expect(find.byType(FajrIntro), findsNothing);
    await unmount(tester);
  });

  testWidgets('a slow restore holds one mark, then opens Today without showing welcome', (tester) async {
    setPhone(tester, reduceMotion: false);
    final backend = _RestoringBackend();
    await tester.pumpWidget(FajrApp(services: fakeServices(backend: backend)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(DawnSymbol), findsOneWidget);
    expect(tester.getCenter(find.byType(DawnSymbol)), const Offset(195, 422));
    expect(find.byType(WelcomeScreen), findsNothing);
    backend.result.complete(demoSession);
    await tester.pump();
    await tester.pump();
    expect(find.byType(WelcomeScreen), findsNothing);
    await settle(tester);
    expect(find.byType(FajrIntro), findsNothing);
    expect(find.byType(DawnSymbol), findsNothing);
    expect(find.byType(TodayScreen), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('both form transitions return to the same welcome screen', (tester) async {
    setPhone(tester, reduceMotion: false);
    await pumpApp(tester, fakeServices());
    final welcome = tester.element(find.byType(WelcomeScreen));
    for (final (label, action) in [('إنشاء حساب جديد', 'متابعة'), ('لدي حساب — تسجيل الدخول', 'التالي')]) {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      expect(tester.takeException(), isNull);
      await settle(tester);
      expect(find.text(action), findsOneWidget);
      await tester.tap(find.byType(FajrBackButton));
      await settle(tester);
      expect(tester.element(find.byType(WelcomeScreen)), same(welcome));
      expect(find.byType(DawnSymbol), findsOneWidget);
    }
    await unmount(tester);
  });

  testWidgets('small phones with larger Arabic text can reach both actions', (tester) async {
    setPhone(tester);
    tester.view.physicalSize = const Size(960, 1704);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await pumpApp(tester, fakeServices());
    for (final label in ['إنشاء حساب جديد', 'لدي حساب — تسجيل الدخول']) {
      await tester.ensureVisible(find.text(label));
      await tester.pump();
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await unmount(tester);
  });
}
