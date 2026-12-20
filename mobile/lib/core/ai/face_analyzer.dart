import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'face_align.dart';
import 'face_embedder.dart';
import 'face_geometry.dart';
import 'face_model_spec.dart';
import 'frame_convert.dart';
import 'liveness.dart';

/// Turns live camera frames into [FaceObservation]s for the liveness challenge.
///
/// Pipeline: CameraImage → NV21/BGRA → ML Kit (contours + eye classification)
/// → screen-space framing, head turn and identity descriptor.
///
/// Identity: when the SFace model is bundled (`assets/models/`), good frames are
/// aligned on five landmarks and embedded with it (strong identity). Otherwise the
/// on-device geometric descriptor ([FaceGeometry]) is used. Only frames that pass a
/// quality gate (frontal, eyes open, enough resolution) produce a descriptor.
/// Raw pixels never leave memory and are never stored.
class FaceAnalyzer {
  /// Creates the recognition model; replaceable in tests.
  final Future<FaceEmbedder?> Function() loadEmbedder;

  FaceAnalyzer({this.loadEmbedder = SFaceEmbedder.tryLoad});

  final FaceDetector _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableContours: true,
      enableClassification: true,
      enableLandmarks: true,
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: 0.15,
    ),
  );

  FaceEmbedder? _embedder;
  bool _loaded = false;
  int consecutiveErrors = 0;
  Object? lastError;

  String get modelVersion => _embedder?.modelVersion ?? FaceGeometry.modelVersion;
  FaceModelSpec get spec => FaceModelSpec.of(modelVersion);
  bool get hasRecognitionModel => _embedder != null;

  Future<void> loadModels() async {
    if (_loaded) return;
    _loaded = true;
    _embedder = await loadEmbedder();
  }

  static const _deviceRotation = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  Future<FaceObservation> analyze(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation orientation, {
    bool wantDescriptor = true,
  }) async {
    try {
      final rotation = FrameConvert.rotationFor(
        isAndroid: Platform.isAndroid,
        sensorOrientation: camera.sensorOrientation,
        frontCamera: camera.lensDirection == CameraLensDirection.front,
        deviceRotationDeg: _deviceRotation[orientation] ?? 0,
      );
      final rot = InputImageRotationValue.fromRawValue(rotation) ?? InputImageRotation.rotation0deg;

      Uint8List bytes;
      InputImageFormat format;
      int bytesPerRow;
      if (Platform.isAndroid) {
        bytes = FrameConvert.toNv21(
          image.width,
          image.height,
          image.planes.map((p) => PlaneData(p.bytes, p.bytesPerRow, p.bytesPerPixel ?? 1)).toList(),
        );
        format = InputImageFormat.nv21;
        bytesPerRow = image.width;
      } else {
        bytes = image.planes.first.bytes;
        format = InputImageFormat.bgra8888;
        bytesPerRow = image.planes.first.bytesPerRow;
      }

      final input = InputImage.fromBytes(
        bytes: bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rot,
          format: format,
          bytesPerRow: bytesPerRow,
        ),
      );
      final faces = await _detector.processImage(input);
      consecutiveErrors = 0;

      final upright = rotation == 90 || rotation == 270
          ? Size(image.height.toDouble(), image.width.toDouble())
          : Size(image.width.toDouble(), image.height.toDouble());
      final mirror = camera.lensDirection == CameraLensDirection.front;

      if (faces.isEmpty) return FaceObservation.none;
      if (faces.length > 1) return FaceObservation(faceCount: faces.length);

      final face = faces.first;
      final points = extractKeypoints(face);
      var descriptor = const <double>[];
      if (wantDescriptor &&
          points != null &&
          isGoodIdentityFrame(
            yaw: face.headEulerAngleY ?? 0,
            pitch: face.headEulerAngleX ?? 0,
            leftEyeOpen: face.leftEyeOpenProbability,
            rightEyeOpen: face.rightEyeOpenProbability,
            points: points,
          )) {
        final embedder = _embedder;
        if (embedder != null) {
          final UprightRgbSource source = Platform.isAndroid
              ? Nv21Source(bytes, image.width, image.height, rotation)
              : Bgra8888Source(bytes, image.width, image.height, bytesPerRow, rotation);
          descriptor = await embedder.embed(FaceAlign.alignedTensor(source, alignmentPoints(points)));
        } else {
          descriptor = FaceGeometry.describe(points);
        }
      }

      return observationFrom(
        box: face.boundingBox,
        frame: upright,
        mirror: mirror,
        yaw: face.headEulerAngleY ?? 0,
        pitch: face.headEulerAngleX ?? 0,
        leftEyeOpen: face.leftEyeOpenProbability,
        rightEyeOpen: face.rightEyeOpenProbability,
        points: points,
        descriptor: descriptor,
      );
    } catch (e) {
      consecutiveErrors++;
      lastError = e;
      if (kDebugMode) debugPrint('FaceAnalyzer error: $e');
      return FaceObservation.none;
    }
  }

  /// Quality gate for identity frames: a frontal face, eyes open, and an inter-eye
  /// distance of at least the template's (~35 px) so the 112×112 crop is not upscaled
  /// noise. Pure, so it is unit-tested.
  static bool isGoodIdentityFrame({
    required double yaw,
    required double pitch,
    double? leftEyeOpen,
    double? rightEyeOpen,
    required Map<FacePoint, P2> points,
  }) {
    if (yaw.abs() > 12 || pitch.abs() > 12) return false;
    if ((leftEyeOpen ?? 1) < 0.5 || (rightEyeOpen ?? 1) < 0.5) return false;
    final l = points[FacePoint.leftEye]!, r = points[FacePoint.rightEye]!;
    final iod = math.sqrt(math.pow(l.x - r.x, 2) + math.pow(l.y - r.y, 2));
    return iod >= 34;
  }

  /// The five alignment landmarks (eye centres, nose tip, mouth corners), template-ordered.
  static List<P2> alignmentPoints(Map<FacePoint, P2> p) => FaceAlign.templateOrder(
        eyeA: p[FacePoint.leftEye]!,
        eyeB: p[FacePoint.rightEye]!,
        noseTip: p[FacePoint.noseTip]!,
        mouthA: p[FacePoint.mouthLeft]!,
        mouthB: p[FacePoint.mouthRight]!,
      );

  /// Builds a screen-space observation. Pure (no ML Kit types besides Rect) so it is unit-tested.
  static FaceObservation observationFrom({
    required Rect box,
    required Size frame,
    required bool mirror,
    required double yaw,
    required double pitch,
    double? leftEyeOpen,
    double? rightEyeOpen,
    Map<FacePoint, P2>? points,
    List<double> descriptor = const [],
  }) {
    var cx = box.center.dx / frame.width;
    if (mirror) cx = 1 - cx;
    final cy = box.center.dy / frame.height;

    // Head turn as the user sees it in the (mirrored) preview: follow the nose tip
    // relative to the eyes; fall back to the yaw sign.
    double turn;
    if (points != null) {
      final l = points[FacePoint.leftEye]!, r = points[FacePoint.rightEye]!;
      final nose = points[FacePoint.noseTip]!;
      final iod = math.max(1.0, (r.x - l.x).abs());
      var dx = (nose.x - (l.x + r.x) / 2) / iod;
      if (mirror) dx = -dx;
      turn = dx.clamp(-1.0, 1.0);
    } else {
      turn = (mirror ? -yaw : yaw) / 45;
    }

    return FaceObservation(
      faceCount: 1,
      yawAbs: yaw.abs(),
      turn: turn.clamp(-1.0, 1.0),
      pitch: pitch,
      leftEyeOpen: leftEyeOpen,
      rightEyeOpen: rightEyeOpen,
      centerX: cx,
      centerY: cy,
      widthFraction: box.width / frame.width,
      descriptor: descriptor,
    );
  }

  /// Extracts the 20 named keypoints from ML Kit contours (upright image space).
  static Map<FacePoint, P2>? extractKeypoints(Face face) {
    List<P2>? c(FaceContourType t) =>
        face.contours[t]?.points.map((p) => P2(p.x.toDouble(), p.y.toDouble())).toList();
    final leftEye = c(FaceContourType.leftEye);
    final rightEye = c(FaceContourType.rightEye);
    final leftBrow = c(FaceContourType.leftEyebrowTop);
    final rightBrow = c(FaceContourType.rightEyebrowTop);
    final bridge = c(FaceContourType.noseBridge);
    final noseBottom = c(FaceContourType.noseBottom);
    final upperLipTop = c(FaceContourType.upperLipTop);
    final lowerLipBottom = c(FaceContourType.lowerLipBottom);
    final outline = c(FaceContourType.face);
    if ([leftEye, rightEye, leftBrow, rightBrow, bridge, noseBottom, upperLipTop, lowerLipBottom, outline]
            .any((e) => e == null || e.isEmpty) ||
        outline!.length < 30) {
      return null;
    }
    return keypointsFromContours(
      leftEye: leftEye!,
      rightEye: rightEye!,
      leftBrow: leftBrow!,
      rightBrow: rightBrow!,
      noseBridge: bridge!,
      noseBottom: noseBottom!,
      upperLipTop: upperLipTop!,
      lowerLipBottom: lowerLipBottom!,
      faceOutline: outline,
    );
  }

  static P2 _mean(List<P2> p) =>
      P2(p.map((e) => e.x).reduce((a, b) => a + b) / p.length, p.map((e) => e.y).reduce((a, b) => a + b) / p.length);

  static double _d(P2 a, P2 b) => math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

  /// Side-agnostic keypoint assignment (works for mirrored or non-mirrored images):
  /// left/right partners are decided by distance to the subject's left eye.
  static Map<FacePoint, P2> keypointsFromContours({
    required List<P2> leftEye,
    required List<P2> rightEye,
    required List<P2> leftBrow,
    required List<P2> rightBrow,
    required List<P2> noseBridge,
    required List<P2> noseBottom,
    required List<P2> upperLipTop,
    required List<P2> lowerLipBottom,
    required List<P2> faceOutline,
  }) {
    final le = _mean(leftEye), re = _mean(rightEye);
    P2 nearest(List<P2> pts, P2 to) => pts.reduce((a, b) => _d(a, to) <= _d(b, to) ? a : b);
    P2 farthest(List<P2> pts, P2 from) => pts.reduce((a, b) => _d(a, from) >= _d(b, from) ? a : b);
    (P2, P2) split(P2 a, P2 b) => _d(a, le) <= _d(b, le) ? (a, b) : (b, a);

    final (noseL, noseR) = split(noseBottom.first, noseBottom.last);
    final (mouthL, mouthR) = split(upperLipTop.first, upperLipTop[_lipCornerIndex(upperLipTop)]);
    final n = faceOutline.length;
    final top = faceOutline.first;
    final chin = farthest(faceOutline, top);
    final (jawL, jawR) = split(faceOutline[n ~/ 4], faceOutline[(3 * n) ~/ 4]);

    return {
      FacePoint.leftEye: le,
      FacePoint.rightEye: re,
      FacePoint.leftEyeOuter: farthest(leftEye, re),
      FacePoint.leftEyeInner: nearest(leftEye, re),
      FacePoint.rightEyeInner: nearest(rightEye, le),
      FacePoint.rightEyeOuter: farthest(rightEye, le),
      FacePoint.leftBrow: _mean(leftBrow),
      FacePoint.rightBrow: _mean(rightBrow),
      FacePoint.noseBridgeTop: noseBridge.first,
      FacePoint.noseTip: noseBridge.last,
      FacePoint.noseLeft: noseL,
      FacePoint.noseRight: noseR,
      FacePoint.mouthLeft: mouthL,
      FacePoint.mouthRight: mouthR,
      FacePoint.upperLip: upperLipTop[upperLipTop.length ~/ 2],
      FacePoint.lowerLip: lowerLipBottom[lowerLipBottom.length ~/ 2],
      FacePoint.chin: chin,
      FacePoint.jawLeft: jawL,
      FacePoint.jawRight: jawR,
      FacePoint.faceTop: top,
    };
  }

  /// The upper-lip-top contour runs corner → corner; the opposite corner is the point
  /// farthest from the first one.
  static int _lipCornerIndex(List<P2> lip) {
    var best = 0;
    var bestD = -1.0;
    for (var i = 0; i < lip.length; i++) {
      final d = _d(lip[i], lip.first);
      if (d > bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  Future<void> dispose() async {
    await _detector.close();
    await _embedder?.close();
  }
}
