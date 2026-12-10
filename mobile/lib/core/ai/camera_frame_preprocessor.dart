import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class PreparedCameraFrame {
  final InputImage mlKitInput;
  final Float32List tensor80x80Rgb;
  final Float32List tensor112x112Rgb;

  const PreparedCameraFrame({
    required this.mlKitInput,
    required this.tensor80x80Rgb,
    required this.tensor112x112Rgb,
  });
}

/// Converts live `CameraImage` (Android YUV420 / NV21 & iOS BGRA8888) into:
/// 1. `InputImage` for Google ML Kit face detection.
/// 2. Center-cropped, normalized `80x80` RGB `Float32List` for `MiniFASNetV2`.
/// 3. Center-cropped, normalized `112x112` RGB `Float32List` for `EdgeFace-XXS / MobileFaceNet`.
/// Raw pixel buffers stay strictly in RAM and are wiped immediately by `FaceVerificationEngine`.
class CameraFramePreprocessor {
  static PreparedCameraFrame? prepare(
    CameraImage image,
    CameraDescription camera,
  ) {
    final mlKitInput = _toMlKitInputImage(image, camera);
    if (mlKitInput == null) return null;

    final t80 = _extractNormalizedRgbTensor(image, 80);
    final t112 = _extractNormalizedRgbTensor(image, 112);

    return PreparedCameraFrame(
      mlKitInput: mlKitInput,
      tensor80x80Rgb: t80,
      tensor112x112Rgb: t112,
    );
  }

  static InputImage? _toMlKitInputImage(
    CameraImage image,
    CameraDescription camera,
  ) {
    final rotation = InputImageRotationValue.fromRawValue(camera.sensorOrientation);
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;

    if (Platform.isAndroid && image.planes.isNotEmpty) {
      final allBytes = BytesBuilder(copy: false);
      for (final plane in image.planes) {
        allBytes.add(plane.bytes);
      }
      return InputImage.fromBytes(
        bytes: allBytes.toBytes(),
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          bytesPerRow: image.planes.first.bytesPerRow,
        ),
      );
    }

    if (Platform.isIOS && image.planes.length == 1) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    return null;
  }

  /// Extracts a center-square crop resized to `[targetSize x targetSize x 3]` normalized to `[-1.0, 1.0]`.
  static Float32List _extractNormalizedRgbTensor(
    CameraImage image,
    int targetSize,
  ) {
    final out = Float32List(targetSize * targetSize * 3);
    final w = image.width;
    final h = image.height;
    final cropSide = w < h ? w : h;
    final offsetX = (w - cropSide) ~/ 2;
    final offsetY = (h - cropSide) ~/ 2;

    if (image.format.group == ImageFormatGroup.bgra8888 && image.planes.isNotEmpty) {
      final bytes = image.planes.first.bytes;
      final rowStride = image.planes.first.bytesPerRow;
      int outIdx = 0;

      for (int y = 0; y < targetSize; y++) {
        final srcY = offsetY + ((y * cropSide) ~/ targetSize);
        for (int x = 0; x < targetSize; x++) {
          final srcX = offsetX + ((x * cropSide) ~/ targetSize);
          final p = srcY * rowStride + srcX * 4;
          if (p + 2 < bytes.length) {
            final b = bytes[p];
            final g = bytes[p + 1];
            final r = bytes[p + 2];
            out[outIdx++] = (r - 127.5) / 128.0;
            out[outIdx++] = (g - 127.5) / 128.0;
            out[outIdx++] = (b - 127.5) / 128.0;
          } else {
            outIdx += 3;
          }
        }
      }
      return out;
    }

    // Android YUV420_888 -> RGB conversion
    if (image.planes.length >= 3) {
      final yPlane = image.planes[0];
      final uPlane = image.planes[1];
      final vPlane = image.planes[2];
      final uvRowStride = uPlane.bytesPerRow;
      final uvPixelStride = uPlane.bytesPerPixel ?? 1;
      int outIdx = 0;

      for (int y = 0; y < targetSize; y++) {
        final srcY = offsetY + ((y * cropSide) ~/ targetSize);
        for (int x = 0; x < targetSize; x++) {
          final srcX = offsetX + ((x * cropSide) ~/ targetSize);
          final yIdx = srcY * yPlane.bytesPerRow + srcX;
          final uvIdx = (srcY ~/ 2) * uvRowStride + (srcX ~/ 2) * uvPixelStride;

          if (yIdx < yPlane.bytes.length &&
              uvIdx < uPlane.bytes.length &&
              uvIdx < vPlane.bytes.length) {
            final yp = yPlane.bytes[yIdx];
            final up = uPlane.bytes[uvIdx];
            final vp = vPlane.bytes[uvIdx];

            final r = (yp + 1.402 * (vp - 128)).clamp(0.0, 255.0);
            final g = (yp - 0.344136 * (up - 128) - 0.714136 * (vp - 128)).clamp(0.0, 255.0);
            final b = (yp + 1.772 * (up - 128)).clamp(0.0, 255.0);

            out[outIdx++] = (r - 127.5) / 128.0;
            out[outIdx++] = (g - 127.5) / 128.0;
            out[outIdx++] = (b - 127.5) / 128.0;
          } else {
            outIdx += 3;
          }
        }
      }
    }

    return out;
  }
}
