import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'face_align.dart';
import 'face_model_spec.dart';

/// Turns an aligned `1×3×112×112` face tensor into an L2-normalised identity vector.
abstract class FaceEmbedder {
  String get modelVersion;
  Future<List<double>> embed(Float32List aligned);
  Future<void> close();
}

/// OpenCV Zoo SFace (`face_recognition_sface_2021dec_int8.onnx`, Apache-2.0), run
/// on-device with ONNX Runtime. Input `data` 1×3×112×112 RGB 0..255, output `fc1` 1×128.
///
/// Each face is embedded twice — as captured and mirrored — and the two are averaged.
/// That is the usual "flip test" (more accurate) and it also makes the vector the same
/// whether or not a phone's front camera mirrors its frames.
class SFaceEmbedder implements FaceEmbedder {
  static const asset = 'assets/models/face_recognition_sface_2021dec_int8.onnx';

  final OrtSession _session;
  final String _input;
  final String _output;

  SFaceEmbedder._(this._session)
      : _input = _session.inputNames.contains('data') ? 'data' : _session.inputNames.first,
        _output = _session.outputNames.contains('fc1') ? 'fc1' : _session.outputNames.first;

  /// Loads the bundled model; null when it is missing or the runtime is unavailable.
  static Future<SFaceEmbedder?> tryLoad() async {
    try {
      final options = OrtSessionOptions(intraOpNumThreads: 2);
      final session = await OnnxRuntime().createSessionFromAsset(asset, options: options);
      return SFaceEmbedder._(session);
    } catch (e) {
      debugPrint('SFace unavailable, using geometric fallback: $e');
      return null;
    }
  }

  @override
  String get modelVersion => FaceModelSpec.sface.version;

  Future<List<double>> _run(Float32List tensor) async {
    final input = await OrtValue.fromList(tensor, const [1, 3, FaceAlign.side, FaceAlign.side]);
    Map<String, OrtValue> outputs = const {};
    try {
      outputs = await _session.run({_input: input});
      final flat = await outputs[_output]!.asFlattenedList();
      return flat.map((e) => (e as num).toDouble()).toList();
    } finally {
      await input.dispose();
      for (final o in outputs.values) {
        await o.dispose();
      }
    }
  }

  @override
  Future<List<double>> embed(Float32List aligned) async {
    final mirror = FaceAlign.mirrored(aligned);
    try {
      final a = FaceAlign.normalized(await _run(aligned));
      final b = FaceAlign.normalized(await _run(mirror));
      return FaceAlign.normalized([for (var i = 0; i < a.length; i++) a[i] + b[i]]);
    } finally {
      // Pixels never outlive the call.
      aligned.fillRange(0, aligned.length, 0);
      mirror.fillRange(0, mirror.length, 0);
    }
  }

  @override
  Future<void> close() => _session.close();
}
