import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:fajr_mobile/core/ai/face_analyzer.dart';
import 'package:fajr_mobile/core/ai/face_geometry.dart';
import 'package:fajr_mobile/core/ai/frame_convert.dart';
import 'package:fajr_mobile/core/ai/liveness.dart';
import 'package:flutter_test/flutter_test.dart';

/// A centred, frontal face with an identity descriptor.
FaceObservation frontal({List<double>? d, double? l = 0.9, double? r = 0.9}) => FaceObservation(
      faceCount: 1,
      yawAbs: 2,
      turn: 0,
      leftEyeOpen: l,
      rightEyeOpen: r,
      centerX: 0.5,
      centerY: 0.5,
      widthFraction: 0.45,
      descriptor: d ?? List.filled(8, 0.5),
    );

FaceObservation turned(double signedTurn, double yaw) =>
    FaceObservation(faceCount: 1, yawAbs: yaw, turn: signedTurn, centerX: 0.5, centerY: 0.5, widthFraction: 0.45, leftEyeOpen: 0.9, rightEyeOpen: 0.9);

/// Canonical face scaled/rotated/translated, with optional per-point jitter.
Map<FacePoint, P2> facePoints({double scale = 80, double angle = 0, double tx = 200, double ty = 260, Map<FacePoint, P2> deform = const {}, int seed = 0, double noise = 0}) {
  final rnd = math.Random(seed);
  return {
    for (final e in FaceGeometry.canonical.entries)
      e.key: () {
        final d = deform[e.key];
        final x = e.value.x + (d?.x ?? 0) + (rnd.nextDouble() - 0.5) * noise;
        final y = e.value.y + (d?.y ?? 0) + (rnd.nextDouble() - 0.5) * noise;
        final c = math.cos(angle), s = math.sin(angle);
        return P2(tx + scale * (x * c - y * s), ty + scale * (x * s + y * c));
      }(),
  };
}

void main() {
  group('LivenessChallenge', () {
    test('passes centre → left → right → blink and yields a unit centroid', () {
      final c = LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.turnLeft, LivenessStep.turnRight, LivenessStep.blink]);
      expect(c.instruction, 'ضع وجهك داخل الإطار');

      for (var i = 0; i < 4; i++) {
        c.onFrame(frontal(d: [1, 0, 0, 0, 0, 0, 0, 0]));
      }
      expect(c.currentStep, LivenessStep.turnLeft);
      expect(c.progress, closeTo(0.25, 1e-9));

      c.onFrame(turned(0.5, 10)); // wrong side: no progress
      expect(c.currentStep, LivenessStep.turnLeft);
      expect(c.stepProgress, 0);
      c.onFrame(turned(-0.4, 12)); // right side, not far enough
      expect(c.stepProgress, closeTo(0.6, 1e-9));
      expect(c.onFrame(turned(-0.6, 24)), isTrue);
      expect(c.currentStep, LivenessStep.turnRight);

      c.onFrame(turned(0.6, 25));
      expect(c.currentStep, LivenessStep.blink);
      expect(c.instruction, 'الآن، ارمش بعينيك');

      c.onFrame(frontal(l: 0.1, r: 0.1)); // closed without being open first: ignored
      expect(c.phase, LivenessPhase.running);
      c.onFrame(frontal());
      c.onFrame(frontal(l: 0.05, r: 0.1));
      expect(c.phase, LivenessPhase.success);
      expect(c.progress, 1);
      expect(c.livenessScore, greaterThan(0.7));

      final n = math.sqrt(c.centroid.fold<double>(0, (s, v) => s + v * v));
      expect(n, closeTo(1, 1e-9));
    });

    test('framing problems give specific guidance and reset the centring hold', () {
      final c = LivenessChallenge(steps: const [LivenessStep.center, LivenessStep.blink]);
      c.onFrame(frontal());
      c.onFrame(frontal());
      expect(c.stepProgress, 0.5);

      c.onFrame(const FaceObservation(faceCount: 2));
      expect(c.issue, FaceIssue.multipleFaces);
      expect(c.instruction, 'يجب أن يظهر وجه واحد فقط');
      expect(c.stepProgress, 0);

      c.onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.1));
      expect(c.instruction, 'اقترب قليلاً من الكاميرا');
      c.onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.95));
      expect(c.instruction, 'ابتعد قليلاً عن الكاميرا');
      c.onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.4, centerX: 0.9));
      expect(c.instruction, 'حرّك وجهك إلى منتصف الإطار');
      c.onFrame(const FaceObservation(faceCount: 1, widthFraction: 0.4, yawAbs: 30));
      expect(c.instruction, 'انظر مباشرة إلى الكاميرا');
    });

    test('times out', () {
      final c = LivenessChallenge(timeLimit: const Duration(seconds: 2));
      c.tick(const Duration(seconds: 1));
      expect(c.phase, LivenessPhase.running);
      c.tick(const Duration(milliseconds: 1001));
      expect(c.phase, LivenessPhase.timeout);
      expect(c.onFrame(frontal()), isFalse);
      expect(c.instruction, contains('انتهى الوقت'));
    });

    test('random order always starts centred and ends with a blink', () {
      for (var seed = 0; seed < 20; seed++) {
        final c = LivenessChallenge(random: math.Random(seed));
        expect(c.steps.first, LivenessStep.center);
        expect(c.steps.last, LivenessStep.blink);
        expect(c.steps.toSet().length, 4);
      }
    });
  });

  group('FaceGeometry descriptor', () {
    test('is invariant to position, scale and in-plane rotation', () {
      final a = FaceGeometry.describe(facePoints());
      final b = FaceGeometry.describe(facePoints(scale: 140, angle: 0.3, tx: 50, ty: 400));
      expect(a.length, FaceGeometry.dim);
      expect(FaceGeometry.cosine(a, b), closeTo(1, 1e-6));
    });

    test('repeat captures of one face agree; a different face does not', () {
      const personA = {FacePoint.chin: P2(0, 0.12), FacePoint.mouthLeft: P2(-0.06, 0), FacePoint.mouthRight: P2(0.06, 0), FacePoint.noseTip: P2(0, 0.05)};
      const personB = {FacePoint.chin: P2(0, -0.1), FacePoint.jawLeft: P2(0.1, 0), FacePoint.jawRight: P2(-0.1, 0), FacePoint.leftBrow: P2(0, 0.08), FacePoint.rightBrow: P2(0, 0.08)};
      final a1 = FaceGeometry.describe(facePoints(deform: personA, seed: 1, noise: 0.01));
      final a2 = FaceGeometry.describe(facePoints(deform: personA, seed: 2, noise: 0.01, scale: 120, angle: -0.2));
      final b1 = FaceGeometry.describe(facePoints(deform: personB, seed: 3, noise: 0.01));
      expect(FaceGeometry.cosine(a1, a2), greaterThan(0.9));
      expect(FaceGeometry.cosine(a1, b1), lessThan(0.5));
    });

    test('returns empty for missing or degenerate keypoints', () {
      expect(FaceGeometry.describe({}), isEmpty);
      final same = {for (final k in FacePoint.values) k: const P2(5, 5)};
      expect(FaceGeometry.describe(same), isEmpty);
    });
  });

  group('FaceAnalyzer.observationFrom', () {
    test('mirrors the front camera so turn and position match what the user sees', () {
      // In the raw (unmirrored) image the nose is to the RIGHT of the eye midpoint.
      final pts = facePoints(deform: const {FacePoint.noseTip: P2(0.4, 0)});
      final front = FaceAnalyzer.observationFrom(
        box: const Rect.fromLTWH(60, 100, 200, 240),
        frame: const Size(480, 640),
        mirror: true,
        yaw: 20,
        pitch: 0,
        points: pts,
      );
      expect(front.turn, lessThan(0)); // appears as a turn to the screen's left
      expect(front.centerX, closeTo(1 - 160 / 480, 1e-9));
      expect(front.widthFraction, closeTo(200 / 480, 1e-9));

      final back = FaceAnalyzer.observationFrom(box: const Rect.fromLTWH(60, 100, 200, 240), frame: const Size(480, 640), mirror: false, yaw: 20, pitch: 0, points: pts);
      expect(back.turn, greaterThan(0));
    });

    test('keypoint assignment is side-agnostic', () {
      List<P2> ring(double cx, double cy, double r) => List.generate(16, (i) => P2(cx + r * math.cos(i * math.pi / 8), cy + r * math.sin(i * math.pi / 8)));
      final k = FaceAnalyzer.keypointsFromContours(
        leftEye: ring(260, 200, 20),
        rightEye: ring(140, 200, 20),
        leftBrow: [const P2(240, 170), const P2(280, 168)],
        rightBrow: [const P2(120, 168), const P2(160, 170)],
        noseBridge: [const P2(200, 200), const P2(200, 260)],
        noseBottom: [const P2(180, 270), const P2(200, 275), const P2(220, 270)],
        upperLipTop: List.generate(11, (i) => P2(160 + i * 8.0, 300 - (i - 5).abs().toDouble())),
        lowerLipBottom: List.generate(9, (i) => P2(165 + i * 9.0, 320)),
        faceOutline: List.generate(36, (i) => P2(200 + 110 * math.sin(i * math.pi / 18), 230 - 140 * math.cos(i * math.pi / 18))),
      );
      expect(k[FacePoint.noseRight]!.x, lessThan(k[FacePoint.noseLeft]!.x)); // nearer the subject's right eye
      expect(k[FacePoint.mouthLeft]!.x, greaterThan(k[FacePoint.mouthRight]!.x));
      expect(k[FacePoint.leftEyeInner]!.x, lessThan(k[FacePoint.leftEyeOuter]!.x));
      expect(k[FacePoint.chin]!.y, greaterThan(k[FacePoint.faceTop]!.y));
      expect(FaceGeometry.describe(k), hasLength(FaceGeometry.dim));
    });
  });

  group('FrameConvert', () {
    test('interleaves YUV_420_888 planes into NV21 respecting strides', () {
      const w = 4, h = 2;
      // Y rows padded to 6 bytes; chroma pixel stride 2 (semi-planar), row stride 4.
      final y = Uint8List.fromList([1, 2, 3, 4, 0, 0, 5, 6, 7, 8, 0, 0]);
      final u = Uint8List.fromList([10, 0, 11, 0]);
      final v = Uint8List.fromList([20, 0, 21, 0]);
      final out = FrameConvert.toNv21(w, h, [PlaneData(y, 6), PlaneData(u, 4, 2), PlaneData(v, 4, 2)]);
      expect(out, [1, 2, 3, 4, 5, 6, 7, 8, 20, 10, 21, 11]);
    });

    test('single-plane frames pass through unchanged', () {
      final nv21 = Uint8List.fromList(List.generate(12, (i) => i));
      expect(identical(FrameConvert.toNv21(4, 2, [PlaneData(nv21, 4)]), nv21), isTrue);
    });

    test('rotation compensation for front and back cameras', () {
      expect(FrameConvert.rotationFor(isAndroid: true, sensorOrientation: 270, frontCamera: true, deviceRotationDeg: 0), 270);
      expect(FrameConvert.rotationFor(isAndroid: true, sensorOrientation: 270, frontCamera: true, deviceRotationDeg: 90), 0);
      expect(FrameConvert.rotationFor(isAndroid: true, sensorOrientation: 90, frontCamera: false, deviceRotationDeg: 0), 90);
      expect(FrameConvert.rotationFor(isAndroid: false, sensorOrientation: 90, frontCamera: true, deviceRotationDeg: 180), 90);
    });

    test('upright ↔ raw coordinate mapping round-trips the corners', () {
      const rawW = 640, rawH = 480;
      expect(FrameConvert.uprightToRaw(0, 0, rawW, rawH, 90), (0, rawH - 1));
      expect(FrameConvert.uprightToRaw(0, 0, rawW, rawH, 270), (rawW - 1, 0));
      expect(FrameConvert.uprightToRaw(0, 0, rawW, rawH, 180), (rawW - 1, rawH - 1));
      expect(FrameConvert.uprightToRaw(3, 4, rawW, rawH, 0), (3, 4));
    });
  });
}
