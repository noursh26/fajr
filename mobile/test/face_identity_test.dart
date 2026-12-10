import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fajr_mobile/core/ai/face_align.dart';
import 'package:fajr_mobile/core/ai/face_analyzer.dart';
import 'package:fajr_mobile/core/ai/face_embedder.dart';
import 'package:fajr_mobile/core/ai/face_geometry.dart';
import 'package:fajr_mobile/core/ai/face_model_spec.dart';
import 'package:fajr_mobile/core/ai/liveness.dart';
import 'package:flutter_test/flutter_test.dart';

FaceObservation frontal(List<double> d, {double l = 0.9, double r = 0.9}) => FaceObservation(
      faceCount: 1,
      yawAbs: 2,
      leftEyeOpen: l,
      rightEyeOpen: r,
      widthFraction: 0.45,
      descriptor: d,
    );

/// A unit vector "identity" pointing mostly along axis [axis], with small noise.
List<double> person(int axis, {int seed = 0}) {
  final rnd = math.Random(seed);
  final v = List<double>.generate(16, (i) => (i == axis ? 1.0 : 0.0) + (rnd.nextDouble() - 0.5) * 0.1);
  return FaceAlign.normalized(v);
}

void main() {
  group('FaceAlign', () {
    test('estimate recovers an exact similarity transform', () {
      const truth = Similarity(1.3, 0.4, -12, 30); // scale ≈ 1.36, ≈ 17°
      final src = [for (final p in FaceAlign.template) P2(p.x * 2 + 100, p.y * 2 + 50)];
      final dst = src.map(truth.apply).toList();
      final est = FaceAlign.estimate(src, dst);
      expect(est.a, closeTo(truth.a, 1e-9));
      expect(est.b, closeTo(truth.b, 1e-9));
      expect(est.tx, closeTo(truth.tx, 1e-7));
      expect(est.ty, closeTo(truth.ty, 1e-7));
    });

    test('inverse undoes the transform', () {
      const t = Similarity(0.7, -0.2, 5, -9);
      final p = t.inverse.apply(t.apply(const P2(13, 42)));
      expect(p.x, closeTo(13, 1e-9));
      expect(p.y, closeTo(42, 1e-9));
    });

    test('templateOrder sorts eyes and mouth corners by image x', () {
      final pts = FaceAlign.templateOrder(
        eyeA: const P2(80, 50),
        eyeB: const P2(40, 52),
        noseTip: const P2(60, 70),
        mouthA: const P2(75, 90),
        mouthB: const P2(45, 91),
      );
      expect(pts.map((p) => p.x).toList(), [40, 80, 60, 45, 75]);
    });

    test('alignment brings landmarks onto the template, whatever the pose', () {
      // Paint a white dot at each landmark of a rotated, scaled face; after alignment the
      // dots must sit on the template positions.
      const w = 400, h = 400;
      const truth = Similarity(2.1 * 0.94, 2.1 * 0.34, 90, 70); // face ≈ 2.2× larger, rotated ~20°
      final landmarks = FaceAlign.template.map(truth.apply).toList();
      final rgb = Uint8List(w * h * 3);
      for (final p in landmarks) {
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final i = ((p.y.round() + dy) * w + p.x.round() + dx) * 3;
            rgb.fillRange(i, i + 3, 255);
          }
        }
      }
      final t = FaceAlign.alignedTensor(RgbSource(rgb, w, h), landmarks);
      expect(t.length, 3 * 112 * 112);
      for (final q in FaceAlign.template) {
        final i = q.y.round() * 112 + q.x.round();
        expect(t[i], greaterThan(150), reason: 'red channel at template point $q');
        expect(t[2 * 112 * 112 + i], greaterThan(150), reason: 'blue channel at template point $q');
      }
      expect(t[5 * 112 + 5], 0); // far from any landmark stays black
      expect(t.every((v) => v == v.roundToDouble() && v >= 0 && v <= 255), isTrue); // 8-bit like OpenCV
    });

    test('NV21 and BGRA sources read the same upright pixel', () {
      // 4×2 raw frame, rotated 90°: upright (0,0) is raw (0, 1).
      final nv21 = Uint8List(4 * 2 + 4)..[1 * 4 + 0] = 200;
      nv21.fillRange(8, 12, 128); // neutral chroma → grey
      final px = Float64List(3);
      Nv21Source(nv21, 4, 2, 90).read(0, 0, px, 0);
      expect(px, [200, 200, 200]);

      final bgra = Uint8List(4 * 2 * 4);
      final i = (1 * 4 + 0) * 4;
      bgra.setAll(i, [10, 20, 30, 255]); // B, G, R, A
      Bgra8888Source(bgra, 4, 2, 16, 90).read(0, 0, px, 0);
      expect(px, [30, 20, 10]);
      Bgra8888Source(bgra, 4, 2, 16, 90).read(-1, 0, px, 0);
      expect(px, [0, 0, 0]); // outside → black border
    });

    test('mirrored flips each row and is its own inverse', () {
      final t = Float32List.fromList(List.generate(3 * 112 * 112, (i) => (i % 112).toDouble()));
      final m = FaceAlign.mirrored(t);
      expect(m[0], 111);
      expect(m[111], 0);
      expect(FaceAlign.mirrored(m), t);
    });
  });

  group('identity quality gate', () {
    Map<FacePoint, P2> points({double iod = 60}) => {
          FacePoint.leftEye: const P2(100, 100),
          FacePoint.rightEye: P2(100 + iod, 100),
        };

    test('accepts a frontal, open-eyed, sharp-enough face', () {
      expect(FaceAnalyzer.isGoodIdentityFrame(yaw: 4, pitch: -3, leftEyeOpen: 0.9, rightEyeOpen: 0.8, points: points()), isTrue);
    });

    test('rejects turned heads, closed eyes and tiny faces', () {
      expect(FaceAnalyzer.isGoodIdentityFrame(yaw: 18, pitch: 0, points: points()), isFalse);
      expect(FaceAnalyzer.isGoodIdentityFrame(yaw: 0, pitch: 16, points: points()), isFalse);
      expect(FaceAnalyzer.isGoodIdentityFrame(yaw: 0, pitch: 0, leftEyeOpen: 0.2, rightEyeOpen: 0.9, points: points()), isFalse);
      expect(FaceAnalyzer.isGoodIdentityFrame(yaw: 0, pitch: 0, points: points(iod: 20)), isFalse);
    });
  });

  group('FaceModelSpec', () {
    test('maps versions to their thresholds', () {
      expect(FaceModelSpec.of('sface_2021dec_int8_flip'), same(FaceModelSpec.sface));
      expect(FaceModelSpec.of('mlkit_geometry_v1'), same(FaceModelSpec.geometry));
      expect(FaceModelSpec.of('edgeface_xxs_v1').learned, isTrue);
      expect(FaceModelSpec.sface.learned, isTrue);
      expect(FaceModelSpec.geometry.learned, isFalse);
    });

    test('a duplicate needs more similarity than a self-match', () {
      for (final s in [FaceModelSpec.sface, FaceModelSpec.geometry]) {
        expect(s.duplicate, greaterThan(s.match));
      }
    });
  });

  group('identity consistency during liveness', () {
    LivenessChallenge challenge() => LivenessChallenge(
          steps: const [LivenessStep.center, LivenessStep.blink],
          consistencyThreshold: FaceModelSpec.sface.consistency,
        );

    test('same person from start to finish succeeds', () {
      final c = challenge();
      for (var i = 0; i < 4; i++) {
        c.onFrame(frontal(person(0, seed: i)));
      }
      c.onFrame(frontal(person(0, seed: 9)));
      c.onFrame(frontal(person(0), l: 0.1, r: 0.1));
      expect(c.phase, LivenessPhase.success);
      expect(c.descriptors.length, 5);
    });

    test('a different face at the end restarts the challenge and says why', () {
      final c = challenge();
      for (var i = 0; i < 4; i++) {
        c.onFrame(frontal(person(0, seed: i))); // e.g. a photo held up to start
      }
      c.onFrame(frontal(person(5))); // someone else finishes
      c.onFrame(frontal(person(5), l: 0.1, r: 0.1));
      expect(c.phase, LivenessPhase.running);
      expect(c.currentStep, LivenessStep.center);
      expect(c.issue, FaceIssue.identityChanged);
      expect(c.descriptors, isEmpty);
      expect(c.instruction, contains('تغيّر الوجه'));

      // The message stays while re-centring, then the challenge can still be passed.
      c.onFrame(frontal(person(5)));
      expect(c.instruction, contains('تغيّر الوجه'));
      for (var i = 0; i < 3; i++) {
        c.onFrame(frontal(person(5, seed: i)));
      }
      expect(c.currentStep, LivenessStep.blink);
      c.onFrame(frontal(person(5, seed: 7)));
      c.onFrame(frontal(person(5), l: 0.1, r: 0.1));
      expect(c.phase, LivenessPhase.success);
    });

    test('closed-eye frames never count, and a blink needs an open-eyed frame first', () {
      final c = challenge();
      for (var i = 0; i < 4; i++) {
        c.onFrame(frontal(person(0, seed: i)));
      }
      // Open eyes but no descriptor (quality gate failed): the blink is not accepted yet.
      c.onFrame(frontal(const []));
      c.onFrame(frontal(person(0), l: 0.1, r: 0.1));
      expect(c.phase, LivenessPhase.running);
      expect(c.descriptors.length, 4);
      c.onFrame(frontal(person(0, seed: 4)));
      c.onFrame(frontal(person(0), l: 0.1, r: 0.1));
      expect(c.phase, LivenessPhase.success);
      expect(c.descriptors.length, 5);
    });

    test('asks for descriptors only while centring and blinking', () {
      final c = LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.turnLeft, LivenessStep.blink]);
      expect(c.wantsDescriptor, isTrue);
      for (var i = 0; i < 4; i++) {
        c.onFrame(frontal(person(0, seed: i)));
      }
      expect(c.currentStep, LivenessStep.turnLeft);
      expect(c.wantsDescriptor, isFalse);
    });
  });

  group('FaceAnalyzer models', () {
    test('falls back to geometry when the recognition model is unavailable', () async {
      final a = FaceAnalyzer(loadEmbedder: () async => null);
      await a.loadModels();
      expect(a.hasRecognitionModel, isFalse);
      expect(a.modelVersion, FaceModelSpec.geometry.version);
    });

    test('reports the learned model when it loads', () async {
      final a = FaceAnalyzer(loadEmbedder: () async => _FakeEmbedder());
      await a.loadModels();
      expect(a.hasRecognitionModel, isTrue);
      expect(a.spec, same(FaceModelSpec.sface));
    });
  });
}

class _FakeEmbedder implements FaceEmbedder {
  @override
  String get modelVersion => FaceModelSpec.sface.version;
  @override
  Future<List<double>> embed(Float32List aligned) async => List.filled(128, 0.1);
  @override
  Future<void> close() async {}
}
