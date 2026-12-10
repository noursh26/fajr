import 'dart:math' as math;

/// A 2D point in image pixels.
class P2 {
  final double x;
  final double y;
  const P2(this.x, this.y);
}

/// Named facial keypoints extracted from ML Kit contours/landmarks (image space).
enum FacePoint {
  leftEye, rightEye, leftEyeOuter, leftEyeInner, rightEyeInner, rightEyeOuter,
  leftBrow, rightBrow, noseBridgeTop, noseTip, noseLeft, noseRight,
  mouthLeft, mouthRight, upperLip, lowerLip, chin, jawLeft, jawRight, faceTop,
}

/// On-device geometric face descriptor (192-d), used when the TFLite recognition
/// model is not bundled. Pose-normalised (eyes horizontal, inter-ocular distance = 1)
/// and expressed as log-deviations from an average face so that two DIFFERENT
/// people are close to uncorrelated while repeated captures of the same person agree.
class FaceGeometry {
  static const int dim = 192;
  static const String modelVersion = 'mlkit_geometry_v1';

  /// Approximate average face in inter-ocular units (x right, y down, eyes on y = 0).
  static const Map<FacePoint, P2> canonical = {
    FacePoint.leftEye: P2(-0.5, 0), FacePoint.rightEye: P2(0.5, 0),
    FacePoint.leftEyeOuter: P2(-0.76, 0.02), FacePoint.leftEyeInner: P2(-0.27, 0.02),
    FacePoint.rightEyeInner: P2(0.27, 0.02), FacePoint.rightEyeOuter: P2(0.76, 0.02),
    FacePoint.leftBrow: P2(-0.52, -0.34), FacePoint.rightBrow: P2(0.52, -0.34),
    FacePoint.noseBridgeTop: P2(0, -0.04), FacePoint.noseTip: P2(0, 0.62),
    FacePoint.noseLeft: P2(-0.2, 0.7), FacePoint.noseRight: P2(0.2, 0.7),
    FacePoint.mouthLeft: P2(-0.4, 1.06), FacePoint.mouthRight: P2(0.4, 1.06),
    FacePoint.upperLip: P2(0, 0.96), FacePoint.lowerLip: P2(0, 1.2),
    FacePoint.chin: P2(0, 1.78), FacePoint.jawLeft: P2(-0.98, 0.96),
    FacePoint.jawRight: P2(0.98, 0.96), FacePoint.faceTop: P2(0, -0.98),
  };

  static List<P2> _normalise(Map<FacePoint, P2> pts) {
    final l = pts[FacePoint.leftEye]!;
    final r = pts[FacePoint.rightEye]!;
    final cx = (l.x + r.x) / 2;
    final cy = (l.y + r.y) / 2;
    final angle = math.atan2(r.y - l.y, r.x - l.x);
    final iod = math.sqrt(math.pow(r.x - l.x, 2) + math.pow(r.y - l.y, 2));
    final cosA = math.cos(-angle);
    final sinA = math.sin(-angle);
    return FacePoint.values.map((k) {
      final p = pts[k]!;
      final dx = p.x - cx;
      final dy = p.y - cy;
      return P2((dx * cosA - dy * sinA) / iod, (dx * sinA + dy * cosA) / iod);
    }).toList();
  }

  static List<double> _pairwise(List<P2> pts) {
    final out = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final dx = pts[i].x - pts[j].x;
        final dy = pts[i].y - pts[j].y;
        out.add(math.sqrt(dx * dx + dy * dy));
      }
    }
    return out;
  }

  static final List<double> _canonicalDistances =
      _pairwise(FacePoint.values.map((k) => canonical[k]!).toList());

  /// Returns the L2-normalised 192-d descriptor, or an empty list when keypoints are missing
  /// or the face is degenerate.
  static const double _anchor = 0.04;

  static List<double> describe(Map<FacePoint, P2> points) {
    if (points.length < FacePoint.values.length) return const [];
    final l = points[FacePoint.leftEye]!;
    final r = points[FacePoint.rightEye]!;
    if ((r.x - l.x).abs() + (r.y - l.y).abs() < 1e-3) return const [];

    final d = _pairwise(_normalise(points));
    final v = List<double>.generate(d.length, (i) => math.log(math.max(d[i], 1e-4) / _canonicalDistances[i]));
    // Remove the shared offset (global proportion bias) so only the shape signature remains.
    final mean = v.reduce((a, b) => a + b) / v.length;
    final centred = v.map((x) => x - mean).toList();
    // The two padding slots carry a small fixed anchor. Without it a face that is
    // very close to the template gives a near-zero vector made only of landmark noise.
    while (centred.length < dim) {
      centred.add(_anchor);
    }
    final norm = math.sqrt(centred.fold<double>(0, (s, x) => s + x * x));
    if (norm < 1e-6) return const [];
    return centred.map((x) => x / norm).toList();
  }

  static double cosine(List<double> a, List<double> b) {
    final n = math.min(a.length, b.length);
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < n; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (math.sqrt(na) * math.sqrt(nb));
  }
}
