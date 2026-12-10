// Writes the app's aligned face tensors for tool/face_parity/face_parity.py to compare
// with OpenCV's reference alignCrop + SFace. Skipped unless FAJR_PARITY_DIR is defined.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fajr_mobile/core/ai/face_align.dart';
import 'package:fajr_mobile/core/ai/face_geometry.dart';
import 'package:flutter_test/flutter_test.dart';

const _dir = String.fromEnvironment('FAJR_PARITY_DIR');

void main() {
  test('write aligned tensors for the OpenCV parity check', () {
    final meta = jsonDecode(File('$_dir/cases.json').readAsStringSync()) as Map<String, dynamic>;
    final src = RgbSource(File('$_dir/image.rgb').readAsBytesSync(), meta['width'] as int, meta['height'] as int);
    final cases = meta['cases'] as List<dynamic>;
    for (var i = 0; i < cases.length; i++) {
      final pts = [for (final p in cases[i] as List<dynamic>) P2((p[0] as num).toDouble(), (p[1] as num).toDouble())];
      final t = FaceAlign.alignedTensor(src, pts);
      File('$_dir/tensor_$i.f32').writeAsBytesSync(Float32List.fromList(t).buffer.asUint8List());
    }
  }, skip: _dir.isEmpty ? 'set --dart-define=FAJR_PARITY_DIR=<dir>' : false);
}
