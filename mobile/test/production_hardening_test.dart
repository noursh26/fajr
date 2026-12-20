import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:fajr_mobile/core/api/http_fajr_backend.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:fajr_mobile/core/platform/screen_security_service.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _StubAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  testWidgets('capture protection stays active until both QR and face views close', (tester) async {
    const channel = MethodChannel('app.fajr/screen_security');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await ScreenSecurityService.enableScreenshotProtection();
    await ScreenSecurityService.enableScreenshotProtection();
    await ScreenSecurityService.disableScreenshotProtection();
    expect(calls, ['enableSecure']);
    await ScreenSecurityService.disableScreenshotProtection();
    expect(calls, ['enableSecure', 'disableSecure']);
  });

  group('OfflineOutboxService production guards', () {
    test('isOnline treats empty list and [none] as offline, mixed wifi+none as online', () {
      expect(OfflineOutboxService.isOnline(const []), isFalse);
      expect(OfflineOutboxService.isOnline(const [ConnectivityResult.none]), isFalse);
      expect(OfflineOutboxService.isOnline(const [ConnectivityResult.wifi]), isTrue);
      expect(OfflineOutboxService.isOnline(const [ConnectivityResult.mobile, ConnectivityResult.none]), isTrue);
    });

    test('isPermanentSyncRejection identifies 409 and 422 only', () {
      expect(OfflineOutboxService.isPermanentSyncRejection(409), isTrue);
      expect(OfflineOutboxService.isPermanentSyncRejection(422), isTrue);
      expect(OfflineOutboxService.isPermanentSyncRejection(401), isFalse);
      expect(OfflineOutboxService.isPermanentSyncRejection(500), isFalse);
      expect(OfflineOutboxService.isPermanentSyncRejection(null), isFalse);
    });

    test('parseSyncResponse extracts self_checkin approval, rejection, and assisted outcomes', () {
      final approved = OfflineOutboxService.parseSyncResponse({
        'self_checkin': {
          'fajr_date': '2026-12-11',
          'status': 'approved',
          'points_awarded': 15,
          'rejection_reason': null,
        },
        'assisted_checkins': [
          {'student_id': 21, 'status': 'rejected', 'reason': 'outside_30min_fajr_window'},
        ],
      });
      expect(approved.selfOutcome?.isApproved, isTrue);
      expect(approved.selfOutcome?.pointsAwarded, 15);
      expect(approved.assistedOutcomes, hasLength(1));
      expect(approved.assistedOutcomes.first.isRejected, isTrue);

      final rejected = OfflineOutboxService.parseSyncResponse({
        'self_checkin': {
          'fajr_date': '2026-12-11',
          'status': 'rejected',
          'rejection_reason': 'outside_mosque_geofence',
        },
      });
      expect(rejected.selfOutcome?.isRejected, isTrue);
      expect(
        OfflineOutboxService.describeRejectionReason(rejected.selfOutcome?.rejectionReason),
        contains('نطاق المسجد'),
      );
    });

    test('flushOutboxDetailed skips cleanly without auth token and clearAuthToken removes it', () async {
      final outbox = OfflineOutboxService(
        apiBaseUrl: 'https://example.test/api/v1',
        crypto: BleTokenService(),
      );
      expect(outbox.hasAuthToken, isFalse);
      final skipped = await outbox.flushOutboxDetailed();
      expect(skipped.syncedRecords, 0);

      outbox.setAuthToken('secret-token', userId: 7);
      expect(outbox.hasAuthToken, isTrue);
      outbox.clearAuthToken();
      expect(outbox.hasAuthToken, isFalse);
    });
  });

  group('HttpFajrBackend malformed response safety', () {
    test('converts captive-portal HTML 200 responses into BackendException instead of TypeError', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'));
      dio.httpClientAdapter = _StubAdapter((_) async => ResponseBody.fromString(
            '<html><body>Captive Portal Login</body></html>',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html'],
            },
          ));
      final crypto = BleTokenService();
      final outbox = OfflineOutboxService(apiBaseUrl: 'https://example.test/api/v1', crypto: crypto, dio: dio);
      final backend = HttpFajrBackend(
        apiBaseUrl: 'https://example.test/api/v1',
        crypto: crypto,
        clock: OfflineClockService(),
        outbox: outbox,
        dio: dio,
      );

      await expectLater(backend.fetchMosques(), throwsA(isA<BackendException>()));
    });

    test('parses valid JSON mosques cleanly', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'));
      dio.httpClientAdapter = _StubAdapter((_) async => ResponseBody.fromString(
            jsonEncode({
              'mosques': [
                {'id': 1, 'name': 'مسجد النور', 'city': 'عمّان'},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          ));
      final crypto = BleTokenService();
      final outbox = OfflineOutboxService(apiBaseUrl: 'https://example.test/api/v1', crypto: crypto, dio: dio);
      final backend = HttpFajrBackend(
        apiBaseUrl: 'https://example.test/api/v1',
        crypto: crypto,
        clock: OfflineClockService(),
        outbox: outbox,
        dio: dio,
      );

      final mosques = await backend.fetchMosques();
      expect(mosques, hasLength(1));
      expect(mosques.first.name, 'مسجد النور');
    });
  });
}
