import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/api/fajr_client.dart';
import 'package:fajr_mobile/core/api/http_fajr_backend.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/location/mosque_fence.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fakes.dart';

class _Transport implements HttpClientAdapter {
  int code = 200;
  Object body = '<html>Network login</html>';
  final sent = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    sent.add(options);
    return ResponseBody.fromString(jsonEncode(body), code, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const base = 'https://example.test/api/v1';
  final crypto = BleTokenService();
  final now = DateTime.now().toUtc();
  final day = now.toIso8601String().substring(0, 10);
  final key = 'self_7_$day';
  final payload = {
    'mosque_id': 1,
    'self_checkin': {'idempotency_key': key, 'primary_method': 'gps_only', 'gps_lat': 31.9539},
    'ble_sightings': [],
  };

  late Directory dir;
  late Dio dio;
  late _Transport transport;
  late OfflineOutboxService queue;
  OfflineOutboxService open(int owner) =>
      OfflineOutboxService(apiBaseUrl: base, crypto: crypto, dio: dio)..setAuthToken('test-$owner', userId: owner);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('fajr-outbox-');
    await databaseFactory.setDatabasesPath(dir.path);
    transport = _Transport();
    dio = Dio(BaseOptions(baseUrl: base))..httpClientAdapter = transport;
    queue = open(7);
  });
  tearDown(() async {
    queue.dispose();
    await databaseFactory.deleteDatabase('${dir.path}/fajr_offline.db');
    await dir.delete(recursive: true);
  });

  test('credential transport blocks remote HTTP and redirects, including background sync', () {
    expect(() => fajrClient('http://example.test/api/v1'), throwsArgumentError);
    expect(() => fajrClient('https://user@example.test/api/v1'), throwsArgumentError);
    expect(dio.options.followRedirects, isFalse);
    expect(dio.options.headers['X-Fajr-App-Build'], '$appBuild');
  });

  for (final status in [401, 403, 426, 503]) {
    test('initial pack HTTP $status respects session validity', () async {
      queue.clearAuthToken();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        if (options.path == '/auth/login') {
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
            'token': '7|new-session',
            'user': {'id': 7, 'mosque_id': 1},
          }));
        } else {
          handler.next(options);
        }
      }));
      transport.code = status;
      transport.body = {'message': 'pack unavailable', 'code': 123};
      final api = HttpFajrBackend(apiBaseUrl: base, crypto: crypto, clock: OfflineClockService(), outbox: queue, dio: dio);
      final login = api.loginWithPin(identifier: 'demo', pin: '1234');
      if (status == 503) {
        expect((await login).token, '7|new-session');
        expect((await api.restoreSession())?.token, '7|new-session');
        expect(queue.hasAuthToken, isTrue);
      } else {
        await expectLater(login, throwsA(isA<BackendException>().having((e) => e.status, 'status', status)));
        expect(await api.restoreSession(), isNull);
        expect(queue.hasAuthToken, isFalse);
      }
      expect(transport.sent.first.path, '/bootstrap/offline-pack');
      expect(transport.sent.first.followRedirects, isFalse);
    });
  }

  test('encrypted SQLite queue survives a fresh open and clears only after a real acknowledgement', () async {
    await queue.enqueueOutboxPayload(idempotencyKey: key, payload: payload);
    await queue.enqueueOutboxPayload(idempotencyKey: key, payload: payload);
    expect(transport.sent, isEmpty);
    expect(await queue.pendingOutboxCount(), 1);
    final db = await databaseFactory.openDatabase('${dir.path}/fajr_offline.db');
    final raw = (await db.query('outbox')).single['payload_json'] as String;
    expect(raw, startsWith('v2.'));
    expect(raw, isNot(contains('31.9539')));
    await db.close();
    queue = open(7);
    final device = DeviceCheckinEngine(
      crypto: crypto,
      clock: OfflineClockService(),
      mesh: MosqueMeshService(crypto),
      outbox: queue,
    );
    expect((await device.todayCheckinState(7)).status, TodayCheckinStatus.savedLocally);

    for (final code in [200, 401, 503]) {
      transport.code = code;
      expect((await queue.flushOutboxDetailed()).syncedRecords, 0);
      expect(await queue.pendingOutboxCount(), 1);
    }
    transport.code = 200;
    for (final invalid in [
      {'fajr_date': '2000-01-01', 'status': 'approved'},
      {'fajr_date': day, 'status': 'unknown'}
    ]) {
      transport.body = {'self_checkin': invalid};
      expect((await queue.flushOutboxDetailed()).syncedRecords, 0);
      expect(await queue.pendingOutboxCount(), 1);
    }
    transport.body = {
      'self_checkin': {'fajr_date': day, 'status': 'approved'}
    };
    expect((await queue.flushOutboxDetailed()).selfOutcome?.isApproved, true);
    expect(await queue.pendingOutboxCount(), 0);
    final sent = transport.sent.last.data as Map;
    expect(jsonDecode(sent['signed_payload']), payload);
    final public = await (await crypto.getOrCreateDeviceKeyPair()).extractPublicKey();
    expect(
        await Ed25519().verify(utf8.encode(sent['signed_payload']),
            signature: Signature(base64Decode(sent['payload_signature_ed25519']), publicKey: public)),
        isTrue);
  });

  test('only an owned queued GPS check-in allows assistance while offline', () async {
    await queue.enqueueOutboxPayload(idempotencyKey: key, payload: payload);
    expect(await queue.hasQueuedLocationProof(7, day), isTrue);
    expect(await queue.hasQueuedLocationProof(8, day), isFalse);
    await queue.enqueueOutboxPayload(idempotencyKey: 'self_7_practice_$day', payload: {
      'self_checkin': {'primary_method': 'peer_qr'}
    });
    expect(await queue.hasQueuedLocationProof(7, 'practice_$day'), isFalse);
  });

  test('account changes isolate queued records, including the recorder of an assisted check-in', () async {
    await queue.enqueueOutboxPayload(idempotencyKey: key, payload: payload);
    await queue.enqueueOutboxPayload(idempotencyKey: 'assist_7_13_$day', payload: {
      'mosque_id': 1,
      'assisted_checkins': [
        {
          'student_id': 13,
          'face_probe_vector': [0.25, 0.75]
        }
      ],
    });
    queue.clearAuthToken();
    queue = open(13);
    expect(await queue.pendingOutboxCount(), 0);
    await queue.flushOutboxDetailed();
    expect(transport.sent, isEmpty);
    await expectLater(queue.enqueueOutboxPayload(idempotencyKey: key, payload: payload), throwsStateError);
    await queue.clearLocalData(deletedOwner: 13);
    queue = open(7);
    expect(await queue.pendingOutboxCount(), 2);
    transport.body = {
      'self_checkin': {'fajr_date': day, 'status': 'rejected', 'rejection_reason': 'outside_mosque_geofence'}
    };
    expect((await queue.flushOutboxDetailed()).selfOutcome?.isRejected, true);
    expect(await queue.pendingOutboxCount(), 1);
    transport.body = {
      'assisted_checkins': [
        {'student_id': 13, 'status': 'pending_review'}
      ]
    };
    expect((await queue.flushOutboxDetailed()).assistedOutcomes.single.studentId, 13);
    expect(await queue.pendingOutboxCount(), 0);
  });

  test('offline points and rankings survive restart without granting attendance or crossing accounts', () async {
    FlutterSecureStorage.setMockInitialValues({'fajr_session_json': jsonEncode(demoSession.toJson())});
    HttpFajrBackend backend() => HttpFajrBackend(
          apiBaseUrl: base,
          crypto: crypto,
          clock: OfflineClockService(),
          outbox: queue,
          dio: dio,
        );
    final api = backend();
    await api.restoreSession();
    transport.body = {'total_points': 48, 'attended_today': true};
    await api.fetchMyPoints();
    transport.body = {
      'entries': [
        {'rank': 1, 'student_id': 7, 'student_name': 'طالب', 'total_points': 48}
      ]
    };
    await api.fetchLeaderboard('mosque');
    final again = backend();
    await again.restoreSession();
    final points = await again.cachedMyPoints();
    expect(points?.totalPoints, 48);
    expect(points?.attendedToday, isFalse);
    expect((await again.cachedLeaderboard('mosque'))?.single.isMe, isTrue);
    expect(await again.cachedLeaderboard('global'), isNull);
    expect(transport.sent.length, 2);
    const storage = FlutterSecureStorage();
    await storage.write(key: 'fajr_session_json', value: jsonEncode({...demoSession.toJson(), 'user_id': 13}));
    final other = backend();
    await other.restoreSession();
    expect(await other.cachedMyPoints(), isNull);
    expect(await other.cachedLeaderboard('mosque'), isNull);
  });

  test('cached device session, fence and schedule restore without a request, logout clears personal data', () async {
    FlutterSecureStorage.setMockInitialValues({'fajr_session_json': jsonEncode(demoSession.toJson())});
    transport.body = {
      'mosque': {'id': 1, 'name': 'مسجد النور', 'latitude': 31.9539, 'longitude': 35.9106, 'geofence_radius_m': 100},
      'fajr_schedule_30d': [
        {
          'fajr_date': day,
          'adhan_utc_ms': 10000,
          'iqamah_utc_ms': 20000,
          'window_closes_utc_ms': 30000,
        }
      ],
    };
    HttpFajrBackend backend() =>
        HttpFajrBackend(apiBaseUrl: base, crypto: crypto, dio: dio, clock: OfflineClockService(), outbox: queue);
    final first = backend();
    await first.refreshSession((await first.restoreSession())!);
    await crypto.saveSelfFaceCentroid(7, [1, 0], 'test');
    expect((await crypto.readSelfFaceCentroid(13)).$1, isNull);
    expect((await crypto.readSelfFaceCentroid(7)).$1, [1, 0]);
    final again = backend();
    expect((await again.restoreSession())!.userId, 7);
    expect((await again.cachedSchedule()).single.fajrDate, day);
    expect((await MosqueFence.load(1))?.limitM, 130);
    expect(transport.sent.length, 1);
    await again.logout();
    expect(await again.cachedSchedule(), isEmpty);
    expect(await MosqueFence.load(1), isNull);
    expect((await crypto.readSelfFaceCentroid(7)).$1, isNull);
    expect(await backend().restoreSession(), isNull);
  });
}
