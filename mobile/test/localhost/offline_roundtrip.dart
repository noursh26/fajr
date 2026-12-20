import 'dart:io';
import 'package:dio/dio.dart';
import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/api/http_fajr_backend.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/location/mosque_fence.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fakes.dart';

class _Location extends OfflineClockService {
  @override
  Future<bool> hasPreciseLocation() async => true;

  double latitude = 33.5;
  @override
  Future<bool> ensureLocationPermission() async => true;
  @override
  Future<DoorGpsLock?> captureDoorGpsPreLock({bool requestPermission = false, Duration timeout = Duration.zero}) async {
    final now = await currentMonotonicUtcMs();
    return DoorGpsLock(
        latitude: latitude,
        longitude: 35.9106,
        gpsSatelliteUtcMs: now,
        monotonicUtcMs: now,
        accuracyM: 7,
        isMockLocation: false);
  }
}

class _NoBle extends MosqueMeshService {
  _NoBle(super.crypto);
  @override
  Future<bool> ensureBluetoothEnabled() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // This process talks exclusively to the disposable localhost fixture.
  HttpOverrides.global = null;
  test('Flutter → Laravel: login, pack, offline verification, signed queue and approval', () async {
    const port = int.fromEnvironment('LOCAL_PORT');
    expect(port, greaterThan(0), reason: 'Run tool/test_offline_sync.sh');
    const base = 'http://127.0.0.1:$port/api/v1';
    FlutterSecureStorage.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('fajr-roundtrip-');
    await databaseFactory.setDatabasesPath(dir.path);
    final crypto = BleTokenService();
    final clock = _Location();
    final dio = Dio(BaseOptions(baseUrl: base, headers: {'Accept': 'application/json'}));
    var offline = false;
    var blocked = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (offline) {
        blocked++;
        h.reject(DioException(requestOptions: r, type: DioExceptionType.connectionError));
      } else {
        h.next(r);
      }
    }, onError: (e, h) {
      if (e.response != null) printOnFailure('HTTP ${e.response?.statusCode} at ${e.requestOptions.path}');
      h.next(e);
    }));
    final queue = OfflineOutboxService(apiBaseUrl: base, crypto: crypto, dio: dio);
    addTearDown(() async {
      queue.dispose();
      await databaseFactory.deleteDatabase('${dir.path}/fajr_offline.db');
      await dir.delete(recursive: true);
    });
    final api = HttpFajrBackend(apiBaseUrl: base, crypto: crypto, clock: clock, outbox: queue, dio: dio);
    final session = await api.loginWithPin(identifier: 'offline_roundtrip', pin: '5827');
    final face = demoFace();
    await api.enrollFace(face, pin: '5827');
    await api.refreshSession(session);
    offline = true;
    final schedule = await api.cachedSchedule();
    expect(schedule.length, 30);
    expect(schedule.first.isTest, isTrue);
    expect(schedule.first.attendanceTicket, isNotEmpty);
    expect(schedule.first.campaignId, isNotNull);
    final engine = DeviceCheckinEngine(crypto: crypto, clock: clock, mesh: _NoBle(crypto), outbox: queue);
    Future<void> prepare() async {
      await engine.probe(mosqueId: session.mosqueId, userId: session.userId);
      await engine.prepareForFace(mosqueId: session.mosqueId, userId: session.userId, window: schedule.first);
    }

    await expectLater(prepare(), throwsA(CheckinFailure.outside));
    expect(await queue.pendingOutboxCount(), 0);
    clock.latitude = 31.9539;
    await prepare();
    expect(await engine.validateOwnFace(face), isNull);
    await engine.saveSelfCheckin(mosqueId: session.mosqueId, userId: session.userId, liveness: face.livenessScore);
    expect(blocked, 0);
    expect((await engine.todayCheckinState(session.userId)).status, TodayCheckinStatus.savedLocally);
    expect((await queue.flushOutboxDetailed()).syncedRecords, 0);
    expect(blocked, 1);
    expect(await queue.pendingOutboxCount(), 1);
    offline = false;
    final reports = await Future.wait([queue.flushOutboxDetailed(), queue.flushOutboxDetailed()]);
    final report = reports.singleWhere((r) => r.selfOutcome != null);
    expect(reports.fold<int>(0, (n, r) => n + r.syncedRecords), 1);
    expect(report.selfOutcome?.isApproved, isTrue, reason: report.selfOutcome?.rejectionReason);
    expect(await queue.pendingOutboxCount(), 0);
    await api.refreshSession(session);
    expect((await engine.todayCheckinState(session.userId)).status, TodayCheckinStatus.approved);
  });
}
