import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fajr_mobile/core/ai/face_geometry.dart';
import 'package:fajr_mobile/core/ai/face_guard.dart';
import 'package:fajr_mobile/core/ai/face_model_spec.dart';
import 'package:flutter_test/flutter_test.dart';

final _key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
const _model = 'sface_2021dec_int8_flip';

List<double> _unit(List<double> v) {
  final n = math.sqrt(v.fold<double>(0, (a, x) => a + x * x));
  return v.map((x) => x / n).toList();
}

/// A deterministic "face" for person [seed].
List<double> _face(int seed) => _unit(List<double>.generate(128, (i) => math.sin((i + 1) * (seed + 1.7)) + 0.01 * seed));

/// [base] nudged towards a random direction so that cosine(base, result) ≈ [target].
List<double> _withSimilarity(List<double> base, double target, int seed) {
  final noise = _unit(List<double>.generate(128, (i) => math.cos((i + 3) * (seed + 0.37) * 1.91)));
  final dot = List.generate(128, (i) => noise[i] * base[i]).fold<double>(0, (a, b) => a + b);
  final ortho = _unit(List.generate(128, (i) => noise[i] - dot * base[i]));
  final s = math.sqrt(1 - target * target);
  return List.generate(128, (i) => target * base[i] + s * ortho[i]);
}

Future<FaceGuardPack> _pack(Map<int, List<double>> faces, {int validUntil = 1 << 52}) async => FaceGuardPack(
      version: 'fg1',
      key: _key,
      validUntilUtcMs: validUntil,
      templates: [
        for (final e in faces.entries)
          FaceGuardTemplate(id: e.key, modelVersion: _model, vector: await FaceGuardTransform.apply(_key, e.value)),
      ],
    );

Future<PeerVerdict> _verify(FaceGuardPack? pack, List<double> probe, {int target = 21, bool supervisor = false, double liveness = 0.9}) =>
    PeerFaceVerifier.verify(
      pack: pack,
      nowUtcMs: 1000,
      targetId: target,
      targetName: 'عبدالله',
      recorderId: 7,
      asSupervisor: supervisor,
      probe: probe,
      liveness: liveness,
      probeModel: _model,
    );

void main() {
  test('the transform matches the server bit for bit (FaceGuardService fixture)', () async {
    final y8 = await FaceGuardTransform.apply(_key, List.generate(8, (i) => math.sin(i + 1.0)));
    const php8 = [0.22344100115159427, 0.6803196534645846, -0.021708193535892706, -1.5083773022351616, -0.602075248594934, -0.8924081451603116, -0.3966679882056837, -0.6564781638998944];
    for (var i = 0; i < 8; i++) {
      expect(y8[i], closeTo(php8[i], 1e-12));
    }
    final y = await FaceGuardTransform.apply(_key, List.generate(128, (i) => math.sin(i + 1.0)));
    expect(y[0], closeTo(-0.7552164375871236, 1e-12));
    expect(y[1], closeTo(0.8121171320422327, 1e-12));
    expect(y[64], closeTo(-0.7996776106996502, 1e-12));
    expect(y[127], closeTo(-0.055805599269288436, 1e-12));
  });

  test('the transform keeps similarity exactly, and the raw template is not what is stored', () async {
    final a = _face(1), b = _face(2);
    final ta = await FaceGuardTransform.apply(_key, a), tb = await FaceGuardTransform.apply(_key, b);
    expect(FaceGeometry.cosine(ta, tb), closeTo(FaceGeometry.cosine(a, b), 1e-12));
    expect(FaceGeometry.cosine(ta, a).abs(), lessThan(0.5));
    final otherDay = await FaceGuardTransform.apply(Uint8List.fromList(List.filled(32, 9)), a);
    expect(FaceGeometry.cosine(ta, otherDay).abs(), lessThan(0.5), reason: 'copies from different days cannot be linked');
  });

  test('the friend\'s real face is verified offline', () async {
    final friend = _face(1);
    final pack = await _pack({21: friend, 22: _face(2), 7: _face(3)});
    final v = await _verify(pack, _withSimilarity(friend, 0.8, 5));
    expect(v.kind, PeerVerdictKind.verified);
  });

  test('another person\'s face is refused — even another member of the mosque', () async {
    final pack = await _pack({21: _face(1), 22: _face(2), 7: _face(3)});
    final stranger = await _verify(pack, _face(9));
    expect(stranger.kind, PeerVerdictKind.blocked);
    final otherMember = await _verify(pack, _withSimilarity(_face(2), 0.85, 4));
    expect(otherMember.kind, PeerVerdictKind.blocked);
  });

  test('a face just under the server threshold is refused on the phone too', () async {
    final friend = _face(1);
    final pack = await _pack({21: friend});
    final atServerLine = _withSimilarity(friend, FaceModelSpec.sface.match + 0.005, 6);
    expect((await _verify(pack, atServerLine)).kind, PeerVerdictKind.blocked);
  });

  test('the recorder pointing the camera at themself is refused', () async {
    final me = _face(3);
    final pack = await _pack({21: _face(1), 7: me});
    expect((await _verify(pack, _withSimilarity(me, 0.9, 8))).message, contains('وجهك أنت'));
  });

  test('a face that resembles two members equally is refused as ambiguous', () async {
    final a = _face(1);
    final twin = _withSimilarity(a, 0.97, 11);
    final pack = await _pack({21: a, 22: twin});
    expect((await _verify(pack, a)).kind, PeerVerdictKind.blocked);
  });

  test('no pack, an expired pack, low liveness or no enrolled face: nothing is accepted', () async {
    final friend = _face(1);
    expect((await _verify(null, friend)).kind, PeerVerdictKind.blocked);
    expect((await _verify(await _pack({21: friend}, validUntil: 10), friend)).kind, PeerVerdictKind.blocked);
    expect((await _verify(await _pack({21: friend}), friend, liveness: 0.5)).kind, PeerVerdictKind.blocked);
    expect((await _verify(await _pack({22: _face(2)}), friend)).kind, PeerVerdictKind.blocked);
  });

  test('a supervisor may record a child with no enrolled face, but only as waiting for a co-signer', () async {
    final v = await _verify(await _pack({22: _face(2)}), _face(1), supervisor: true);
    expect(v.kind, PeerVerdictKind.needsCosign);
    final wrong = await _verify(await _pack({21: _face(1)}), _face(9), supervisor: true);
    expect(wrong.kind, PeerVerdictKind.blocked, reason: 'an enrolled child must still match, even for a supervisor');
  });
}
