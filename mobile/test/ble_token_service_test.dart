import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fajr_mobile/core/ai/face_verification_engine.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';

void main() {
  group('BleTokenService & Face Math', () {
    final service = BleTokenService();

    test('generates valid 16-byte Rotating BLE Service UUID starting with fa1a', () async {
      const seedHex =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final uuid1 = await service.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: 1,
        userId: 42,
        unixSecondsUtc: 1765340000,
      );
      final uuid2 = await service.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: 1,
        userId: 42,
        unixSecondsUtc: 1765340000,
      );
      final uuidNextSlot = await service.generateRotatingBleUuid(
        seedHex: seedHex,
        mosqueId: 1,
        userId: 42,
        unixSecondsUtc: 1765340015,
      );

      expect(uuid1.length, 36);
      expect(uuid1.startsWith('fa1a0001-'), isTrue);
      expect(uuid1, equals(uuid2));
      expect(uuid1, isNot(equals(uuidNextSlot)));
    });

    test('cosineSimilarity returns 1.0 for identical vectors and 0.0 for orthogonal', () {
      expect(service.cosineSimilarity([1.0, 0.0, 0.0], [1.0, 0.0, 0.0]), closeTo(1.0, 0.0001));
      expect(service.cosineSimilarity([1.0, 0.0, 0.0], [0.0, 1.0, 0.0]), closeTo(0.0, 0.0001));
    });

    test('buildEnrollmentCentroid produces a unit L2-normalized vector', () {
      final engine = FaceVerificationEngine();
      final centroid = engine.buildEnrollmentCentroid([
        [1.0, 0.0, 0.0],
        [0.9, 0.1, 0.0],
        [0.95, -0.05, 0.0],
      ]);
      final norm = sqrt(centroid.fold<double>(0.0, (sum, v) => sum + v * v));
      expect(norm, closeTo(1.0, 0.0001));
    });
  });
}
