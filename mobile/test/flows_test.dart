import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/design/motion.dart';
import 'package:fajr_mobile/design/visuals.dart';
import 'package:fajr_mobile/features/account/account_screen.dart';
import 'package:fajr_mobile/features/face/face_scan_screen.dart';
import 'package:fajr_mobile/features/home/today_screen.dart';
import 'package:fajr_mobile/features/leaderboard/leaderboard_screen.dart';
import 'package:fajr_mobile/features/points/points_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

Future<void> tapText(WidgetTester tester, String text, {bool last = false}) async {
  final f = last ? find.text(text).last : find.text(text).first;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settle(tester);
}

Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.descendant(of: find.byType(PinPad), matching: find.text(d)));
    await tester.pump(const Duration(milliseconds: 60));
  }
  await settle(tester);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('new account: one question per step, automatic username, passkey offer', (tester) async {
    setPhone(tester);
    final backend = FakeBackend.openNow();
    final engine = FakeEngine();
    final scans = <FaceScanMode>[];
    await pumpApp(
        tester,
        fakeServices(
            backend: backend,
            engine: engine,
            onScan: (m) {
              scans.add(m);
              return demoFace();
            }));

    expect(find.text('رجال الفجر'), findsOneWidget);
    await tapText(tester, 'إنشاء حساب جديد');

    // 1. Name → the username appears by itself.
    expect(find.text('1/7'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'محمد أحمد');
    await settle(tester);
    expect(find.text('mohammad.a.4821'), findsWidgets);
    await tapText(tester, 'متابعة');

    // 2. Age group.
    expect(find.text('2/7'), findsOneWidget);
    await tapText(tester, 'متابعة'); // nothing chosen → stays
    expect(find.text('2/7'), findsOneWidget);
    await tapText(tester, '18 سنة فأكثر');
    await tapText(tester, 'متابعة');

    // 3. Mosque.
    await tapText(tester, 'مسجد الهدى');
    await tapText(tester, 'متابعة');

    // 4–5. PIN and confirmation (weak PINs refused).
    await enterPin(tester, '1234');
    expect(find.textContaining('أصعب'), findsWidgets);
    await enterPin(tester, '2580');
    await enterPin(tester, '2581');
    expect(find.textContaining('غير متطابق'), findsWidgets);
    await enterPin(tester, '2580');

    // 6. Face.
    await tapText(tester, 'ابدأ المسح');
    expect(scans, [FaceScanMode.enroll]);
    await tapText(tester, 'متابعة');

    // 7. Review, then create.
    expect(find.text('مسجد الهدى'), findsOneWidget);
    await tapText(tester, 'إنشاء الحساب');

    final r = backend.lastRegistration!;
    expect(r.name, 'محمد أحمد');
    expect(r.username, 'mohammad.a.4821');
    expect(r.mosqueId, 2);
    expect(r.pin, '2580');
    expect(r.ageGroup, 'adult');
    expect(r.face.modelVersion, 'mlkit_geometry_v1');
    expect(engine.calls, contains('saveOwnFace'));

    expect(find.text('أهلاً بك يا محمد!'), findsOneWidget);
    await tapText(tester, 'إضافة مفتاح مرور');
    expect(backend.calls.any((c) => c.startsWith('registerPasskey')), isTrue);
    await tapText(tester, 'ابدأ');
    expect(find.text('تحقق الآن'), findsOneWidget);
    await unmount(tester);
  });

  for (final group in ['10 سنوات أو أقل', 'من 11 إلى 14 سنة', 'من 15 إلى 17 سنة']) {
    final child = group.startsWith('10');
    testWidgets('registration asks for guardian consent and only scans the guardian through age ten ($group)',
        (tester) async {
      setPhone(tester);
      final backend = FakeBackend();
      var scans = 0;
      await pumpApp(
          tester,
          fakeServices(
              backend: backend,
              onScan: (m) {
                scans++;
                return demoFace(v: scans * 0.1);
              }));
      await tapText(tester, 'إنشاء حساب جديد');
      await tester.enterText(find.byType(TextField).first, 'سامي خالد');
      await settle(tester);
      await tapText(tester, 'متابعة');
      await tapText(tester, group);
      await tapText(tester, 'متابعة');
      expect(find.text('3/8'), findsOneWidget); // guardian step added
      await tapText(tester, 'مسجد النور');
      await tapText(tester, 'متابعة');
      await enterPin(tester, '1593');
      await enterPin(tester, '1593');
      await tapText(tester, 'ابدأ المسح');
      await tapText(tester, 'متابعة');
      await tester.enterText(find.byType(TextField).first, 'أحمد سامي');
      await settle(tester);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await settle(tester);
      if (child) {
        await tester.ensureVisible(find.text('ابدأ المسح'));
        await tapText(tester, 'ابدأ المسح');
      } else {
        expect(find.text('ابدأ المسح'), findsNothing);
      }
      await tapText(tester, 'متابعة');
      await tapText(tester, 'إنشاء الحساب');
      expect(scans, child ? 2 : 1);
      expect(backend.lastRegistration!.guardianName, 'أحمد سامي');
      expect(backend.lastRegistration!.guardianFace, child ? isNotNull : isNull);
      await unmount(tester);
    });
  }
  testWidgets('sign in with username and PIN; wrong PIN shakes and clears', (tester) async {
    setPhone(tester);
    final backend = FakeBackend.openNow()..loginError = const BackendException('اسم المستخدم أو الرمز غير صحيح');
    await pumpApp(tester, fakeServices(backend: backend));
    await tapText(tester, 'لدي حساب — تسجيل الدخول');
    await tester.enterText(find.byType(TextField).first, 'mohammad.a.4821');
    await tapText(tester, 'التالي');
    await enterPin(tester, '1111');
    expect(find.text('اسم المستخدم أو الرمز غير صحيح'), findsOneWidget);

    backend.loginError = null;
    await enterPin(tester, '2580');
    expect(backend.calls.last, 'login:mohammad.a.4821:2580');
    expect(find.text('تحقق الآن'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('check-in: closed window blocks premature check-in before Adhan', (tester) async {
    setPhone(tester);
    final engine = FakeEngine();
    // 32 minutes before Adhan (05:12) — check-in must be blocked cleanly.
    await pumpScreen(
      tester,
      fakeServices(backend: FakeBackend(), engine: engine, session: demoSession),
      Scaffold(body: TodayScreen(now: () => DateTime(2026, 12, 11, 4, 40))),
    );
    expect(find.text('يُفتح التسجيل بعد'), findsOneWidget);
    expect(find.textContaining('الإقامة بعد'), findsOneWidget);
    expect(find.text('تحقق الآن'), findsNothing);
    expect(engine.calls, isEmpty);
    await unmount(tester);
  });

  testWidgets('check-in: Bluetooth finds the mosque → face → saved locally → approved / rejected', (tester) async {
    setPhone(tester);
    final backend = FakeBackend.openNow();
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: backend, engine: engine, session: demoSession));
    await tapText(tester, 'تحقق الآن');
    // Bluetooth found the mosque: the circle is now the face scan, with no extra tap.
    expect(find.text('تأكيد بالوجه'), findsOneWidget);
    await tapText(tester, 'تأكيد بالوجه');
    // Saved locally only: must NOT claim server approval or optimistically increment streak (stays 9).
    expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);
    expect(find.text('تم اعتماد حضورك!'), findsNothing);
    expect(find.descendant(of: find.byType(AnimatedNumber), matching: find.text('9')), findsOneWidget);
    expect(find.text('10'), findsNothing);
    expect(engine.calls, ['probe', 'self:1:7']);

    // Server sync approves the check-in -> transitions to approved & pulls confirmed streak.
    backend.attendedToday = true;
    backend.streakDays = 10;
    engine.emitSync(OutboxSyncReport(
      syncedRecords: 1,
      selfOutcome: SyncedSelfCheckinOutcome(
          fajrDate: DateTime.now().toIso8601String().substring(0, 10), status: 'approved', pointsAwarded: 15),
    ));
    await settle(tester);
    expect(find.text('تم اعتماد حضورك!'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('check-in: server rejection surfaces Arabic reason honestly', (tester) async {
    setPhone(tester);
    final backend = FakeBackend.openNow();
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: backend, engine: engine, session: demoSession));
    await tapText(tester, 'تحقق الآن');
    await tapText(tester, 'تأكيد بالوجه');
    expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);

    engine.emitSync(OutboxSyncReport(
      syncedRecords: 1,
      selfOutcome: SyncedSelfCheckinOutcome(
        fajrDate: DateTime.now().toIso8601String().substring(0, 10),
        status: 'rejected',
        rejectionReason: 'outside_30min_fajr_window',
      ),
    ));
    await settle(tester);
    expect(find.text('لم يُعتمد التسجيل'), findsOneWidget);
    expect(find.text('تم التسجيل خارج نافذة صلاة الفجر المسموحة.'), findsWidgets);
    await unmount(tester);
  });

  testWidgets('check-in: nobody nearby → GPS takes over on its own → face', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..outcome = ProbeOutcome.nobody;
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await tapText(tester, 'تحقق الآن');
    expect(engine.calls, ['probe', 'gps']);
    expect(find.text('تأكيد بالوجه'), findsOneWidget);
    await tapText(tester, 'تأكيد بالوجه');
    expect(engine.calls, ['probe', 'gps', 'self:${demoSession.mosqueId}:${demoSession.userId}']);
    expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('check-in: Bluetooth off → GPS; both fail → the button becomes "try again"', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()
      ..outcome = ProbeOutcome.bluetoothOff
      ..gpsFix = false;
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await tapText(tester, 'تحقق الآن');
    expect(engine.calls, ['probe', 'gps']);
    expect(find.text('تعذّر التحقق'), findsOneWidget);
    expect(find.text('شغّل الموقع واقترب من باب المسجد ثم حاول مجددًا.'), findsOneWidget);
    expect(find.text('تأكيد بالوجه'), findsNothing);

    engine.gpsFix = true;
    await tapText(tester, 'أعد المحاولة');
    expect(engine.calls, ['probe', 'gps', 'probe', 'gps']);
    expect(find.text('تأكيد بالوجه'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('check-in by a friend\'s QR inside the circle', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..outcome = ProbeOutcome.nobody;
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await tapText(tester, 'رمز QR');
    expect(find.text('وجّه الكاميرا لرمز صديقك'), findsOneWidget);
    await tapText(tester, 'اعرض رمزي');
    expect(find.text('رمزي'), findsOneWidget);
    await tapText(tester, 'امسح رمز صديق');
    await tapText(tester, 'محاكاة مسح الرمز');
    expect(engine.calls, ['qr']);
    await tapText(tester, 'تأكيد بالوجه');
    expect(engine.calls, ['qr', 'self:${demoSession.mosqueId}:${demoSession.userId}']);
    expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a face that does not match is refused and nothing is saved', (tester) async {
    setPhone(tester);
    final engine = FakeEngine()..ownFaceProblem = 'الوجه لا يطابق صاحب الحساب';
    await pumpApp(tester, fakeServices(backend: FakeBackend.openNow(), engine: engine, session: demoSession));
    await tapText(tester, 'تحقق الآن');
    await tapText(tester, 'تأكيد بالوجه');
    expect(engine.calls, ['probe']);
    expect(find.text('الوجه لا يطابق صاحب الحساب'), findsOneWidget);
    expect(find.text('حُفظ حضورك على الهاتف'), findsNothing);
    expect(find.text('تم اعتماد حضورك!'), findsNothing);
    await unmount(tester);
  });

  testWidgets('tabs: points, leaderboard and account all load', (tester) async {
    setPhone(tester);
    final backend = FakeBackend();
    await pumpApp(tester, fakeServices(backend: backend, session: demoSession));

    await tapText(tester, 'نقاطي');
    expect(find.text('مجموع نقاطك'), findsOneWidget);
    expect(find.text('كيف أكسب النقاط؟'), findsOneWidget);
    expect(find.text('+25'), findsOneWidget);

    await tapText(tester, 'الترتيب');
    expect(find.text('محمد أحمد (أنت)'), findsOneWidget);
    await tapText(tester, 'المساجد');

    await tapText(tester, 'حسابي');
    expect(find.text('@mohammad.a.4821'), findsOneWidget);
    await tapText(tester, 'طلب عذر ليوم');
    await tapText(tester, 'مرض');
    await tapText(tester, 'إرسال الطلب');
    expect(backend.calls, contains('freeze:مرض'));

    await tapText(tester, 'تسجيل الخروج');
    await tapText(tester, 'تسجيل الخروج', last: true); // dialog confirm
    expect(backend.calls, contains('logout'));
    expect(find.text('إنشاء حساب جديد'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('points error state retries', (tester) async {
    setPhone(tester);
    final backend = FakeBackend()..failPoints = true;
    await pumpApp(tester, fakeServices(backend: backend, session: demoSession));
    await tapText(tester, 'نقاطي');
    expect(find.text('تعذّر تحميل النقاط'), findsOneWidget);
    backend.failPoints = false;
    await tapText(tester, 'إعادة المحاولة');
    expect(find.text('مجموع نقاطك'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('supervisor only sees attendance controls', (tester) async {
    setPhone(tester);
    final backend = FakeBackend();
    await pumpApp(tester, fakeServices(backend: backend, session: supervisorSession));
    await tapText(tester, 'الإشراف');
    expect(find.text('مراجعة الحضور'), findsOneWidget);
    expect(find.text('نقاط الطلاب'), findsNothing);
    expect(find.text('منح / خصم نقاط'), findsNothing);
    expect(find.text('تأكيد'), findsNothing);
    expect(find.text('اعتراض'), findsNothing);
    await unmount(tester);
  });

  testWidgets('switching tabs with animations enabled hides previous pages completely', (tester) async {
    setPhone(tester, reduceMotion: false);
    final backend = FakeBackend();
    await pumpApp(tester, fakeServices(backend: backend, session: demoSession));

    double effectiveOpacityOf(Type screenType) {
      final element = tester.element(find.byType(screenType, skipOffstage: false));
      var opacity = 1.0;
      element.visitAncestorElements((ancestor) {
        final ro = ancestor.renderObject;
        if (ro is RenderAnimatedOpacity) {
          opacity *= ro.opacity.value;
        } else if (ro is RenderOpacity) {
          opacity *= ro.opacity;
        }
        return true;
      });
      return opacity;
    }

    // Start on Today.
    expect(find.byType(TodayScreen), findsOneWidget);
    expect(effectiveOpacityOf(TodayScreen), 1.0);

    // Jump out of order to Account (skipping Points & Leaderboard).
    await tapText(tester, 'حسابي');
    expect(find.byType(AccountScreen), findsOneWidget);
    expect(effectiveOpacityOf(AccountScreen), 1.0);
    expect(find.byType(TodayScreen), findsNothing);
    expect(effectiveOpacityOf(TodayScreen), 0.0);
    final accountState = tester.state(find.byType(AccountScreen, skipOffstage: false));

    // Visit Points (inserted before Account in tab order) — Account state must stay intact and hidden.
    await tapText(tester, 'نقاطي');
    expect(find.byType(PointsScreen), findsOneWidget);
    expect(effectiveOpacityOf(PointsScreen), 1.0);
    expect(find.byType(TodayScreen), findsNothing);
    expect(find.byType(AccountScreen), findsNothing);
    expect(effectiveOpacityOf(AccountScreen), 0.0);
    expect(tester.state(find.byType(AccountScreen, skipOffstage: false)), same(accountState));

    // Rapidly switch across tabs, then settle on Leaderboard.
    await tester.tap(find.text('حسابي').last);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('اليوم').last);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('الترتيب').last);
    await settle(tester);

    expect(find.byType(LeaderboardScreen), findsOneWidget);
    expect(effectiveOpacityOf(LeaderboardScreen), 1.0);
    expect(find.byType(TodayScreen), findsNothing);
    expect(find.byType(PointsScreen), findsNothing);
    expect(find.byType(AccountScreen), findsNothing);
    expect(effectiveOpacityOf(TodayScreen), 0.0);
    expect(effectiveOpacityOf(PointsScreen), 0.0);
    expect(effectiveOpacityOf(AccountScreen), 0.0);

    // Return to Today (earlier index in Stack) — later tabs must not paint on top.
    await tapText(tester, 'اليوم');
    expect(find.byType(TodayScreen), findsOneWidget);
    expect(effectiveOpacityOf(TodayScreen), 1.0);
    expect(find.byType(PointsScreen), findsNothing);
    expect(find.byType(LeaderboardScreen), findsNothing);
    expect(find.byType(AccountScreen), findsNothing);

    // Logging out with animations enabled while TodayScreen's 1s timer ticks must not throw.
    await tapText(tester, 'حسابي');
    await tapText(tester, 'تسجيل الخروج');
    await tapText(tester, 'تسجيل الخروج', last: true);
    await tester.pump(const Duration(milliseconds: 1100));
    await settle(tester);
    expect(find.text('إنشاء حساب جديد'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('TodayScreen has zero layout overflow at 320x640 with 135% text scale across check-in states', (tester) async {
    tester.view.physicalSize = const Size(960, 1920); // 320 x 640 @3x
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });

    final backend = FakeBackend.openNow();
    final engine = FakeEngine();
    await pumpApp(tester, fakeServices(backend: backend, engine: engine, session: demoSession));
    expect(tester.takeException(), isNull);

    await tapText(tester, 'تحقق الآن');
    await tapText(tester, 'تأكيد بالوجه');
    expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);
    expect(tester.takeException(), isNull);

    engine.emitSync(OutboxSyncReport(
      syncedRecords: 1,
      selfOutcome:
          SyncedSelfCheckinOutcome(fajrDate: DateTime.now().toIso8601String().substring(0, 10), status: 'awaiting_quorum'),
    ));
    await settle(tester);
    expect(find.text('بانتظار مزامنة الأجهزة'), findsOneWidget);
    expect(tester.takeException(), isNull);

    engine.emitSync(OutboxSyncReport(
      syncedRecords: 1,
      selfOutcome: SyncedSelfCheckinOutcome(
          fajrDate: DateTime.now().toIso8601String().substring(0, 10),
          status: 'rejected',
          rejectionReason: 'outside_mosque_geofence'),
    ));
    await settle(tester);
    expect(find.text('لم يُعتمد التسجيل'), findsOneWidget);
    expect(tester.takeException(), isNull);

    engine.emitSync(OutboxSyncReport(
      syncedRecords: 1,
      selfOutcome: SyncedSelfCheckinOutcome(
          fajrDate: DateTime.now().toIso8601String().substring(0, 10), status: 'approved', pointsAwarded: 15),
    ));
    await settle(tester);
    expect(find.text('تم اعتماد حضورك!'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });
}
