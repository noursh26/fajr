import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<void> tap(WidgetTester t, String label) async {
    final finder = find.text(label).last;
    await t.ensureVisible(finder);
    await t.pump();
    await t.tap(finder);
    await settle(t);
  }

  for (final brightness in Brightness.values) {
    testWidgets('320px, enlarged Arabic, ${brightness.name}: move through all supervisor tabs', (t) async {
      setPhone(t, brightness: brightness, reduceMotion: brightness == Brightness.dark);
      t.view.physicalSize = const Size(960, 1920);
      t.platformDispatcher.textScaleFactorTestValue = 1.35;
      await pumpApp(t, fakeServices(backend: FakeBackend.openNow(), session: supervisorSession));
      for (final name in ['نقاطي', 'الترتيب', 'الإشراف', 'حسابي', 'اليوم']) {
        await tap(t, name);
        expect(t.takeException(), isNull, reason: name);
      }
      await unmount(t);
    });
  }

  testWidgets('a hidden tab releases its camera and cannot finish a cancelled attempt', (t) async {
    setPhone(t, reduceMotion: false);
    final engine = FakeEngine();
    await pumpApp(t, fakeServices(backend: FakeBackend.openNow(), session: demoSession, engine: engine));
    await tap(t, 'تحقق الآن');
    expect(find.byType(FakeFaceRing), findsOneWidget);
    await tap(t, 'حسابي');
    expect(find.byType(FakeFaceRing, skipOffstage: false), findsNothing);
    await tap(t, 'اليوم');
    expect(find.text('تحقق الآن'), findsOneWidget);
    expect(engine.calls.any((call) => call.startsWith('self:')), isFalse);
    await unmount(t);
  });

  testWidgets('compact screen with large text can reach sign-in and create account', (t) async {
    setPhone(t);
    t.view.physicalSize = const Size(960, 1704);
    t.platformDispatcher.textScaleFactorTestValue = 1.35;
    await pumpApp(t, fakeServices());
    expect(t.takeException(), isNull);
    await tap(t, 'إنشاء حساب جديد');
    expect(t.takeException(), isNull);
    await unmount(t);
  });
}
