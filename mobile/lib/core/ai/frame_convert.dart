import 'dart:typed_data';

/// One image plane, decoupled from `package:camera` so conversions are unit-testable.
class PlaneData {
  final Uint8List bytes;
  final int bytesPerRow;
  final int bytesPerPixel;
  const PlaneData(this.bytes, this.bytesPerRow, [this.bytesPerPixel = 1]);
}

/// Pixel-format helpers for feeding camera frames to ML Kit and TFLite.
///
/// ML Kit on Android accepts only NV21 / YV12 byte buffers. The old code concatenated the
/// three YUV_420_888 planes and labelled them with the raw format — ML Kit rejected every
/// frame, which is why face detection "never worked". We now request NV21 from the camera
/// and, if a device still delivers three planes, interleave them into proper NV21 here.
class FrameConvert {
  /// Converts Android YUV_420_888 planes (respecting row/pixel strides) into NV21.
  /// A single-plane frame is assumed to be NV21 already and is returned unchanged.
  static Uint8List toNv21(int width, int height, List<PlaneData> planes) {
    if (planes.length == 1) return planes.first.bytes;
    final y = planes[0], u = planes[1], v = planes[2];
    final cw = width ~/ 2, ch = height ~/ 2;
    final out = Uint8List(width * height + cw * ch * 2);
    var o = 0;
    for (var row = 0; row < height; row++) {
      final start = row * y.bytesPerRow;
      final end = start + width;
      if (end <= y.bytes.length) {
        out.setRange(o, o + width, y.bytes, start);
      } else if (start < y.bytes.length) {
        out.setRange(o, o + (y.bytes.length - start), y.bytes, start);
      }
      o += width;
    }
    for (var row = 0; row < ch; row++) {
      for (var col = 0; col < cw; col++) {
        final vi = row * v.bytesPerRow + col * v.bytesPerPixel;
        final ui = row * u.bytesPerRow + col * u.bytesPerPixel;
        out[o++] = vi < v.bytes.length ? v.bytes[vi] : 128;
        out[o++] = ui < u.bytes.length ? u.bytes[ui] : 128;
      }
    }
    return out;
  }

  /// Android rotation compensation (see ML Kit docs): degrees to rotate the raw sensor
  /// image clockwise so the face is upright.
  static int rotationFor({
    required bool isAndroid,
    required int sensorOrientation,
    required bool frontCamera,
    required int deviceRotationDeg,
  }) {
    if (!isAndroid) return sensorOrientation % 360;
    return frontCamera
        ? (sensorOrientation + deviceRotationDeg) % 360
        : (sensorOrientation - deviceRotationDeg + 360) % 360;
  }

  /// Maps a coordinate in the upright image back to the raw sensor image.
  static (int, int) uprightToRaw(int x, int y, int rawW, int rawH, int rotation) {
    switch (rotation) {
      case 90:
        return (y, rawH - 1 - x);
      case 180:
        return (rawW - 1 - x, rawH - 1 - y);
      case 270:
        return (rawW - 1 - y, x);
      default:
        return (x, y);
    }
  }

  /// Crops [side]×[side] RGB (normalised to [-1, 1]) around an upright-space square
  /// (left, top, size) from an NV21 buffer. Used for the optional TFLite models.
  static Float32List cropNv21ToRgb({
    required Uint8List nv21,
    required int rawW,
    required int rawH,
    required int rotation,
    required double left,
    required double top,
    required double size,
    required int side,
  }) {
    final out = Float32List(side * side * 3);
    final frame = rawW * rawH;
    var k = 0;
    for (var j = 0; j < side; j++) {
      for (var i = 0; i < side; i++) {
        final ux = (left + (i + 0.5) * size / side).floor();
        final uy = (top + (j + 0.5) * size / side).floor();
        final (rx, ry) = uprightToRaw(ux, uy, rawW, rawH, rotation);
        if (rx < 0 || ry < 0 || rx >= rawW || ry >= rawH) {
          k += 3;
          continue;
        }
        final yv = nv21[ry * rawW + rx];
        final uvi = frame + (ry >> 1) * rawW + (rx & ~1);
        final vv = uvi < nv21.length ? nv21[uvi] : 128;
        final uv = uvi + 1 < nv21.length ? nv21[uvi + 1] : 128;
        final r = (yv + 1.402 * (vv - 128)).clamp(0, 255);
        final g = (yv - 0.344136 * (uv - 128) - 0.714136 * (vv - 128)).clamp(0, 255);
        final b = (yv + 1.772 * (uv - 128)).clamp(0, 255);
        out[k++] = (r - 127.5) / 128;
        out[k++] = (g - 127.5) / 128;
        out[k++] = (b - 127.5) / 128;
      }
    }
    return out;
  }
}
