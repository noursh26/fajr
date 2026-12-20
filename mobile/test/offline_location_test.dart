import 'dart:async';
import 'dart:math' as math;

import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/location/mosque_fence.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';
import 'support/harness.dart';

const mosque = {'id': 1, 'latitude': 31.9539, 'longitude': 35.9106, 'geofence_radius_m': 100};
const peer = CapturedBleSighting(ephemeralUuid: 'fa1a', rssi: -50, timeSlot: 1, observedAtUtcMs: 1);

DoorGpsLock fix(int now, {double latitude = 31.9539, double accuracy = 8, int age = 0, bool mock = false}) => DoorGpsLock(
    latitude: latitude,
    longitude: 35.9106,
    gpsSatelliteUtcMs: now - age,
    monotonicUtcMs: now,
    accuracyM: accuracy,
    isMockLocation: mock);

class _Clock extends OfflineClockService {
  @override
  Future<bool> hasPreciseLocation() async => true;

  int now = DateTime.now().millisecondsSinceEpoch;
  bool allowed = true;
  int reads = 0;
  DoorGpsLock? location;
  Completer<DoorGpsLock?>? pending;

  @override
  Future<int> currentMonotonicUtcMs() async => now;
  @override
  Future<bool> ensureLocationPermission() async => allowed;
  @override
  Future<DoorGpsLock?> captureDoorGpsPreLock({bool requestPermission = false, Duration timeout = Duration.zero}) async {
    reads++;
    if (pending != null) return pending!.future;
    return location;
  }
}

class _Radio extends MosqueMeshService {
  bool nearby = false;
  bool enabled = true;
  _Radio() : super(BleTokenService());
  @override
  Future<bool> ensureBluetoothEnabled() async => enabled;
  @override
  Future<List<CapturedBleSighting>> runMutualMeshSweep({
    required int mosqueId,
    required int userId,
    required int currentUtcMs,
    Duration duration = Duration.zero,
  }) async =>
      nearby ? [peer] : [];
}

class _Outbox extends OfflineOutboxService {
  _Outbox() : super(apiBaseUrl: 'https://example.test', crypto: BleTokenService());
  bool fail = false;
  final saved = <Map<String, dynamic>>[];
  @override
  Future<void> enqueueOutboxPayload({required String idempotencyKey, required Map<String, dynamic> payload}) async {
    if (fail) throw StateError('Storage full');
    saved.add(payload);
  }

  @override
  Future<bool> hasPendingSelf(int userId, String day) async => saved.isNotEmpty;
  @override
  Future<int> pendingOutboxCount() async => saved.length;
  @override
  void startInstantConnectivitySync({void Function(int)? onSynced, void Function(OutboxSyncReport)? onSyncedReport}) {}
}

void main() {
  setUpAll(loadAppFonts);
  late _Clock clock;
  late _Radio radio;
  late _Outbox outbox;
  late DeviceCheckinEngine engine;
  late FakeBackend backend;
  late FajrDayWindow window;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await MosqueFence.cache(mosque, 1);
    clock = _Clock();
    radio = _Radio();
    outbox = _Outbox();
    engine = DeviceCheckinEngine(crypto: BleTokenService(), clock: clock, mesh: radio, outbox: outbox);
    await engine.saveOwnFace(demoFace(), userId: 7);
    backend = FakeBackend.openNow()..failPoints = true;
    window = (await backend.cachedSchedule()).single;
  });

  Future<void> start() async {
    await engine.probe(mosqueId: 1, userId: 7);
    await engine.prepareForFace(mosqueId: 1, userId: 7, window: window);
  }

  Future<void> save() => engine.saveSelfCheckin(mosqueId: 1, userId: 7, liveness: 0.9);

  Future<void> open(WidgetTester tester) async {
    setPhone(tester);
    await pumpApp(tester, fakeServices(backend: backend, engine: engine, session: demoSession));
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).first);
    await settle(tester);
  }

  for (final method in ['gps_only', 'bluetooth_off', 'ble_mesh', 'peer_qr']) {
    testWidgets('$method: distant fix stops BEFORE face, then a fresh in-range attempt saves offline', (tester) async {
      clock.location = fix(clock.now, latitude: 33.5);
      radio.nearby = method == 'ble_mesh';
      radio.enabled = method != 'bluetooth_off';
      await open(tester);
      if (method == 'peer_qr') {
        await tap(tester, 'رمز QR');
        expect(find.text('محاكاة مسح الرمز'), findsNothing);
      } else {
        await tap(tester, 'تحقق الآن');
      }
      expect(find.text(CheckinFailure.outside.message), findsOneWidget);
      expect(find.byType(FakeFaceRing), findsNothing);
      expect(outbox.saved, isEmpty);
      expect(clock.reads, 1);

      clock.location = fix(clock.now);
      await tap(tester, 'أعد المحاولة');
      await tap(tester, 'تأكيد بالوجه');
      expect(find.text('حُفظ حضورك على الهاتف'), findsOneWidget);
      expect(outbox.saved.single['self_checkin']['primary_method'], 'gps_only');
      expect(clock.reads, 2);
      await unmount(tester);
    });
  }

  testWidgets('QR is offered after GPS and nearby detection fail, then checks the position again', (tester) async {
    clock.location = null;
    await open(tester);
    await tap(tester, 'رمز QR');
    expect(find.text('محاكاة مسح الرمز'), findsOneWidget);
    expect(clock.reads, 1);
    clock.location = fix(clock.now, latitude: 33.5);
    await tap(tester, 'محاكاة مسح الرمز');
    expect(find.text(CheckinFailure.outside.message), findsOneWidget);
    expect(outbox.saved, isEmpty);
    expect(clock.reads, 2);
    await unmount(tester);
  });

  testWidgets('the main action falls back to QR automatically when no GPS fix or peer is available', (tester) async {
    clock.location = null;
    await open(tester);
    await tap(tester, 'تحقق الآن');
    expect(find.text('محاكاة مسح الرمز'), findsOneWidget);
    expect(outbox.saved, isEmpty);
    await unmount(tester);
  });

  testWidgets('cancelling while locating ignores a late result', (tester) async {
    clock.pending = Completer();
    await open(tester);
    await tap(tester, 'تحقق الآن');
    await tap(tester, 'إلغاء');
    clock.pending!.complete(fix(clock.now));
    await settle(tester);
    expect(find.byType(FakeFaceRing), findsNothing);
    expect(outbox.saved, isEmpty);
    await unmount(tester);
  });

  testWidgets('failed SQLite insert leaves no receipt or camera retry loop', (tester) async {
    clock.location = fix(clock.now);
    outbox.fail = true;
    await open(tester);
    await tap(tester, 'تحقق الآن');
    await tap(tester, 'تأكيد بالوجه');
    expect(find.textContaining('تعذّر الحفظ'), findsOneWidget);
    expect(find.byType(FakeFaceRing), findsNothing);
    expect(await engine.checkedInToday(7), isFalse);
    await unmount(tester);
  });

  test('a different account cannot verify against the saved face on this device', () async {
    await engine.todayCheckinState(7);
    expect(await engine.validateOwnFace(demoFace()), isNull);
    await engine.todayCheckinState(8);
    expect(await engine.validateOwnFace(demoFace()), isNotNull);
  });

  test('a prior-day sync cannot erase a newer receipt for the same account', () async {
    final today = DateTime.fromMillisecondsSinceEpoch(clock.now, isUtc: true).toIso8601String().substring(0, 10);
    await DeviceCheckinEngine.persistSyncedSelfOutcome(
        userId: 7, outcome: SyncedSelfCheckinOutcome(fajrDate: today, status: 'approved'));
    await DeviceCheckinEngine.persistSyncedSelfOutcome(
        userId: 7, outcome: const SyncedSelfCheckinOutcome(fajrDate: '2000-01-01', status: 'rejected'));
    expect((await engine.todayCheckinState(7)).status, TodayCheckinStatus.approved);
  });

  test('matches server rounding and both the minimum and configured tolerance', () {
    final fence = MosqueFence.parse(mosque, 1)!;
    double north(double meters) => 31.9539 + (meters / 6371000) * 180 / math.pi;
    expect(fence.limitM, 130);
    expect(MosqueFence.parse({...mosque, 'geofence_radius_m': 40}, 1)!.limitM, 70);
    expect(MosqueFence.parse(mosque, 2), isNull);
    expect(MosqueFence.parse({...mosque, 'latitude': double.nan}, 1), isNull);
    fence.check(fix(clock.now, latitude: north(108)), clock.now, window);
    expect(() => fence.check(fix(clock.now, latitude: north(108.01)), clock.now, window), throwsA(CheckinFailure.outside));
  });

  test('mock, inaccurate, stale, invalid, missing, denied, and unconfigured fixes fail locally', () async {
    for (final (location, failure) in [
      (fix(clock.now, mock: true), CheckinFailure.simulated),
      (fix(clock.now, accuracy: 600), CheckinFailure.inaccurate),
      (fix(clock.now, age: 120001), CheckinFailure.expired),
      (fix(clock.now, latitude: double.infinity), CheckinFailure.missing),
      (null, CheckinFailure.missing),
    ]) {
      clock.location = location;
      await expectLater(start(), throwsA(failure));
      await expectLater(save(), throwsA(CheckinFailure.interrupted));
    }
    clock.allowed = false;
    await expectLater(start(), throwsA(CheckinFailure.denied));
    clock.allowed = true;
    await MosqueFence.clear();
    clock.location = fix(clock.now);
    await expectLater(start(), throwsA(CheckinFailure.missingMosque));
    expect(outbox.saved, isEmpty);
  });

  test('practice receipts never close the live check-in on the same day', () async {
    final today = DateTime.fromMillisecondsSinceEpoch(clock.now, isUtc: true).toIso8601String().substring(0, 10);
    const store = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
    await store.write(
        key: 'fajr_schedule_json',
        value: '[{"campaign_id":4,"fajr_date":"$today","adhan_utc_ms":1,"iqamah_utc_ms":2,"window_closes_utc_ms":3}]');
    await DeviceCheckinEngine.persistSyncedSelfOutcome(
        userId: 7, outcome: SyncedSelfCheckinOutcome(fajrDate: today, status: 'approved', isTest: true, campaignId: 4));
    expect((await engine.todayCheckinState(7)).status, TodayCheckinStatus.none);
    await DeviceCheckinEngine.persistSyncedSelfOutcome(
        userId: 7, outcome: SyncedSelfCheckinOutcome(fajrDate: today, status: 'approved', campaignId: 4));
    expect((await engine.todayCheckinState(7)).status, TodayCheckinStatus.approved);
  });

  test('a valid location cannot be used after it expires or the window closes', () async {
    clock.location = fix(clock.now);
    await start();
    clock.now += 120001;
    await expectLater(save(), throwsA(CheckinFailure.expired));
    clock.location = fix(clock.now);
    await start();
    clock.now = window.windowClosesUtcMs + 1;
    await expectLater(save(), throwsA(CheckinFailure.closed));
    expect(outbox.saved, isEmpty);
  });

  test('a later GPS attempt cannot inherit sightings from BLE', () async {
    radio.nearby = true;
    await start();
    radio.enabled = false;
    clock.location = fix(clock.now);
    await start();
    await save();
    expect(outbox.saved.single['self_checkin']['primary_method'], 'gps_only');
    expect(outbox.saved.single['ble_sightings'], isEmpty);
    await expectLater(save(), throwsA(CheckinFailure.interrupted));
  });
}
