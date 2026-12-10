import 'dart:math';

import 'package:fajr_mobile/core/api/fajr_backend.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/core/auth/username_suggester.dart';
import 'package:fajr_mobile/core/passkey/passkey_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  group('UsernameSuggester (mirrors the server UsernameGenerator)', () {
    test('transliterates Arabic names', () {
      expect(UsernameSuggester.base('محمد أحمد'), 'mohammad.a');
      expect(UsernameSuggester.base('عبد الله خالد'), 'abdullah.k');
      expect(UsernameSuggester.base('سامي'), 'sami');
      expect(UsernameSuggester.base('   '), 'fajr');
    });

    test('preview adds four digits', () {
      expect(UsernameSuggester.preview('يوسف', random: Random(1)), matches(RegExp(r'^yousef\.\d{4}$')));
    });
  });

  group('PasskeyCoordinator', () {
    test('creates a passkey by signing the server challenge, then signs in with it', () async {
      final backend = FakeBackend();
      final vault = FakeVault();
      final c = PasskeyCoordinator(backend: backend, vault: vault);

      final stored = await c.create(demoSession);
      expect(stored.credentialId, 'cred-1');
      expect(stored.displayName, 'محمد');
      expect(backend.calls, contains('registerPasskey:challenge-1:sig'));
      expect((await vault.stored())?.username, 'mohammad.a.4821');

      final session = await c.signIn();
      expect(session.userId, demoSession.userId);
      expect(backend.calls.last, 'passkeyLogin:cred-1:sig');
    });

    test('messages match the server format', () {
      expect(PasskeyMessages.register(7, 'abc'), 'fajr-passkey-register:v1:7:abc');
      expect(PasskeyMessages.login('cred', 'abc'), 'fajr-passkey-login:v1:cred:abc');
    });

    test('refuses on unsupported devices and when the user cancels', () async {
      final vault = FakeVault()..supported = false;
      final c = PasskeyCoordinator(backend: FakeBackend(), vault: vault);
      expect(() => c.create(demoSession), throwsA(isA<BackendException>()));

      vault
        ..supported = true
        ..approve = false;
      await expectLater(c.create(demoSession), throwsA(isA<BackendException>().having((e) => e.code, 'code', 'CANCELLED')));
    });

    test('a revoked passkey is forgotten on this phone', () async {
      final vault = FakeVault(stored: const StoredPasskey(credentialId: 'cred-1', displayName: 'محمد', username: 'm'))..signature = 'revoked';
      final c = PasskeyCoordinator(backend: FakeBackend(), vault: vault);
      await expectLater(c.signIn(), throwsA(isA<BackendException>()));
      expect(await vault.stored(), isNull);
    });
  });

  test('PointsSummary parses the /points/me payload', () {
    final s = PointsSummary.fromJson({
      'total_points': 120,
      'checkin_points': 100,
      'adjustment_points': 20,
      'current_streak': 4,
      'longest_streak': 9,
      'approved_days': 12,
      'attended_today': true,
      'next_potential': 15,
      'next_milestone': {'at': 7, 'points': 30, 'left': 3},
      'hint': 'x',
      'rules': [
        {'name': 'حضور', 'kind': 'completion', 'description': '10'}
      ],
      'timeline': [
        {
          'type': 'checkin',
          'date': '2026-12-10',
          'points': 14,
          'title': 'حضور الفجر',
          'breakdown': [
            {'label': 'حضور', 'points': 10},
            {'label': 'استمرار', 'points': 4}
          ]
        }
      ],
    });
    expect(s.totalPoints, 120);
    expect(s.attendedToday, isTrue);
    expect(s.nextMilestone!.left, 3);
    expect(s.timeline.single.breakdown.map((b) => b.points), [10, 4]);
  });
}
