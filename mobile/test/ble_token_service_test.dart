import 'package:flutter_test/flutter_test.dart';
import 'package:fajr_mobile/core/crypto/ble_token_service.dart';

void main() {
  group('BleTokenService & Face Math', () {
    final service = BleTokenService();

    test('opaque BLE identifiers reveal time slots only, including rollover', () async {
      final code = await service.generateRotatingBleUuid(
        seedHex: 'ab' * 32,
        mosqueId: 7,
        userId: 14,
        unixSecondsUtc: 0xFFFFFF * 15,
      );
      bool matches(int slot, {int user = 3, int mosque = 7}) =>
          BleTokenService.matchesPeerHeader(code, mosqueId: mosque, userId: user, slot: slot);
      expect(matches(0xFFFFFF), isTrue);
      expect(matches(0x1000001), isTrue);
      expect(matches(0x1000002), isFalse);
      expect(matches(0xFFFFFF, user: 14), isTrue);
      expect(matches(0xFFFFFF, mosque: 8), isTrue);
      expect(BleTokenService.matchesPeerHeader('fa1a', mosqueId: 7, userId: 3, slot: 1), isFalse);
    });

    test('generates valid 16-byte Rotating BLE Service UUID starting with fa1b', () async {
      const seedHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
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
      expect(uuid1.startsWith('fa1b'), isTrue);
      expect(uuid1, equals(uuid2));
      expect(uuid1, isNot(equals(uuidNextSlot)));
    });

    test('unsigned legacy JSON cannot be signed retroactively', () async {
      await expectLater(service.openRecord('self_1_2026-12-10', '{}'), throwsFormatException);
    });

    test('cosineSimilarity returns 1.0 for identical vectors and 0.0 for orthogonal', () {
      expect(service.cosineSimilarity([1.0, 0.0, 0.0], [1.0, 0.0, 0.0]), closeTo(1.0, 0.0001));
      expect(service.cosineSimilarity([1.0, 0.0, 0.0], [0.0, 1.0, 0.0]), closeTo(0.0, 0.0001));
    });
  });
}
