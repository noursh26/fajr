import 'dart:math' as math;
import 'dart:typed_data';

import 'face_geometry.dart';
import 'frame_convert.dart';

/// Reads RGB pixels of a camera frame in *upright* coordinates (the space ML Kit
/// reports landmarks in), whatever the raw sensor orientation and pixel format.
abstract class UprightRgbSource {
  /// Writes R, G, B (0..255) of the upright pixel (x, y) into [out] at [o].
  /// Pixels outside the frame are black, like OpenCV's constant border.
  void read(int x, int y, Float64List out, int o);
}

/// Android NV21 buffer (full-range BT.601, as delivered by the camera).
class Nv21Source implements UprightRgbSource {
  final Uint8List nv21;
  final int rawW, rawH, rotation;
  Nv21Source(this.nv21, this.rawW, this.rawH, this.rotation);

  @override
  void read(int x, int y, Float64List out, int o) {
    final (rx, ry) = FrameConvert.uprightToRaw(x, y, rawW, rawH, rotation);
    if (rx < 0 || ry < 0 || rx >= rawW || ry >= rawH) {
      out[o] = 0;
      out[o + 1] = 0;
      out[o + 2] = 0;
      return;
    }
    final yv = nv21[ry * rawW + rx];
    final uvi = rawW * rawH + (ry >> 1) * rawW + (rx & ~1);
    final v = uvi < nv21.length ? nv21[uvi] - 128 : 0;
    final u = uvi + 1 < nv21.length ? nv21[uvi + 1] - 128 : 0;
    // Rounded like an 8-bit RGB image, which is what the reference pipeline warps.
    out[o] = (yv + 1.402 * v).round().clamp(0, 255).toDouble();
    out[o + 1] = (yv - 0.344136 * u - 0.714136 * v).round().clamp(0, 255).toDouble();
    out[o + 2] = (yv + 1.772 * u).round().clamp(0, 255).toDouble();
  }
}

/// iOS BGRA8888 buffer.
class Bgra8888Source implements UprightRgbSource {
  final Uint8List bytes;
  final int rawW, rawH, bytesPerRow, rotation;
  Bgra8888Source(this.bytes, this.rawW, this.rawH, this.bytesPerRow, this.rotation);

  @override
  void read(int x, int y, Float64List out, int o) {
    final (rx, ry) = FrameConvert.uprightToRaw(x, y, rawW, rawH, rotation);
    final i = ry * bytesPerRow + rx * 4;
    if (rx < 0 || ry < 0 || rx >= rawW || ry >= rawH || i + 2 >= bytes.length) {
      out[o] = 0;
      out[o + 1] = 0;
      out[o + 2] = 0;
      return;
    }
    out[o] = bytes[i + 2].toDouble();
    out[o + 1] = bytes[i + 1].toDouble();
    out[o + 2] = bytes[i].toDouble();
  }
}

/// Plain interleaved RGB image that is already upright (tests and tooling).
class RgbSource implements UprightRgbSource {
  final Uint8List rgb;
  final int width, height;
  RgbSource(this.rgb, this.width, this.height);

  @override
  void read(int x, int y, Float64List out, int o) {
    if (x < 0 || y < 0 || x >= width || y >= height) {
      out[o] = 0;
      out[o + 1] = 0;
      out[o + 2] = 0;
      return;
    }
    final i = (y * width + x) * 3;
    out[o] = rgb[i].toDouble();
    out[o + 1] = rgb[i + 1].toDouble();
    out[o + 2] = rgb[i + 2].toDouble();
  }
}

/// A 2-D similarity transform `p' = [a -b; b a]·p + (tx, ty)` (rotation, uniform scale, shift).
class Similarity {
  final double a, b, tx, ty;
  const Similarity(this.a, this.b, this.tx, this.ty);

  double get scale => math.sqrt(a * a + b * b);

  P2 apply(P2 p) => P2(a * p.x - b * p.y + tx, b * p.x + a * p.y + ty);

  Similarity get inverse {
    final d = a * a + b * b;
    final ia = a / d, ib = -b / d;
    return Similarity(ia, ib, -(ia * tx - ib * ty), -(ib * tx + ia * ty));
  }
}

/// Face alignment for 112×112 recognition models (ArcFace / SFace template).
///
/// Mirrors OpenCV's `FaceRecognizerSF::alignCrop`: a least-squares similarity
/// transform from five landmarks to a fixed template, then bilinear warping with a
/// black border. Matching that exactly is what makes the published accuracy apply.
class FaceAlign {
  static const int side = 112;

  /// Template, in image order: eye on the image's left, eye on the image's right,
  /// nose tip, mouth corner on the image's left, mouth corner on the image's right.
  static const List<P2> template = [
    P2(38.2946, 51.6963),
    P2(73.5318, 51.5014),
    P2(56.0252, 71.7366),
    P2(41.5493, 92.3655),
    P2(70.7299, 92.2041),
  ];

  /// Least-squares similarity (Umeyama, no reflection) mapping [src] onto [dst].
  static Similarity estimate(List<P2> src, List<P2> dst) {
    assert(src.length == dst.length && src.length >= 2);
    final n = src.length;
    var msx = 0.0, msy = 0.0, mdx = 0.0, mdy = 0.0;
    for (var i = 0; i < n; i++) {
      msx += src[i].x;
      msy += src[i].y;
      mdx += dst[i].x;
      mdy += dst[i].y;
    }
    msx /= n;
    msy /= n;
    mdx /= n;
    mdy /= n;
    var num1 = 0.0, num2 = 0.0, den = 0.0;
    for (var i = 0; i < n; i++) {
      final sx = src[i].x - msx, sy = src[i].y - msy;
      final dx = dst[i].x - mdx, dy = dst[i].y - mdy;
      num1 += sx * dx + sy * dy;
      num2 += sx * dy - sy * dx;
      den += sx * sx + sy * sy;
    }
    if (den == 0) return Similarity(1, 0, mdx - msx, mdy - msy);
    final a = num1 / den, b = num2 / den;
    return Similarity(a, b, mdx - (a * msx - b * msy), mdy - (b * msx + a * msy));
  }

  /// Orders five upright-image landmarks as the template expects.
  static List<P2> templateOrder({
    required P2 eyeA,
    required P2 eyeB,
    required P2 noseTip,
    required P2 mouthA,
    required P2 mouthB,
  }) {
    final eyes = eyeA.x <= eyeB.x ? [eyeA, eyeB] : [eyeB, eyeA];
    final mouth = mouthA.x <= mouthB.x ? [mouthA, mouthB] : [mouthB, mouthA];
    return [eyes[0], eyes[1], noseTip, mouth[0], mouth[1]];
  }

  /// Warps the face into a `1×3×112×112` RGB tensor with 0..255 values — the layout of
  /// OpenCV's `blobFromImage(aligned, 1, 112×112, 0, swapRB: true)`.
  ///
  /// Reproduces OpenCV's `alignCrop` (`warpAffine`, bilinear, black border) including its
  /// rounding to an 8-bit image: the int8 model reacts to sub-pixel differences, so
  /// feeding it exactly what the reference pipeline feeds it is what makes the published
  /// accuracy apply here (verified by tool/face_parity).
  static Float32List alignedTensor(UprightRgbSource src, List<P2> landmarks) {
    final inv = estimate(landmarks, template).inverse;
    const plane = side * side;
    final out = Float32List(3 * plane);
    final px = Float64List(12); // four neighbours × RGB
    for (var v = 0; v < side; v++) {
      for (var u = 0; u < side; u++) {
        final sx = inv.a * u - inv.b * v + inv.tx;
        final sy = inv.b * u + inv.a * v + inv.ty;
        final x0 = sx.floor(), y0 = sy.floor();
        final fx = sx - x0, fy = sy - y0;
        src.read(x0, y0, px, 0);
        src.read(x0 + 1, y0, px, 3);
        src.read(x0, y0 + 1, px, 6);
        src.read(x0 + 1, y0 + 1, px, 9);
        final w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy;
        final k = v * side + u;
        for (var c = 0; c < 3; c++) {
          final value = px[c] * w00 + px[3 + c] * w10 + px[6 + c] * w01 + px[9 + c] * w11;
          out[c * plane + k] = value.round().clamp(0, 255).toDouble();
        }
      }
    }
    return out;
  }

  /// Horizontal mirror of a `1×3×112×112` tensor. The template is symmetric, so the
  /// mirror is itself an aligned face ("flip test").
  static Float32List mirrored(Float32List t) {
    final out = Float32List(t.length);
    for (var c = 0; c < 3; c++) {
      for (var v = 0; v < side; v++) {
        final row = c * side * side + v * side;
        for (var u = 0; u < side; u++) {
          out[row + u] = t[row + side - 1 - u];
        }
      }
    }
    return out;
  }

  /// L2-normalises a vector (returns it unchanged when it is all zeros).
  static List<double> normalized(List<double> v) {
    final n = math.sqrt(v.fold<double>(0, (s, x) => s + x * x));
    return n == 0 ? List<double>.of(v) : v.map((x) => x / n).toList();
  }
}
