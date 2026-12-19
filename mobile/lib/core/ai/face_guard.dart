import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'face_geometry.dart';
import 'face_model_spec.dart';

/// Offline check of a friend's face (assisted check-in).
///
/// The server sends each enrolled member's template only after a keyed orthogonal
/// transform that keeps cosine similarity exactly (see `FaceGuardService` on the server,
/// which this must match bit for bit). The phone applies the same transform to the live
/// probe and compares. The key is per mosque and per day, so the stored numbers cannot be
/// matched with any other copy of a template and expire on their own.
class FaceGuardTemplate {
  final int id;
  final String? modelVersion;
  final List<double> vector;

  const FaceGuardTemplate({required this.id, required this.modelVersion, required this.vector});

  factory FaceGuardTemplate.fromJson(Map<String, dynamic> j) => FaceGuardTemplate(
        id: (j['id'] as num).toInt(),
        modelVersion: j['model_version'] as String?,
        vector: (j['t'] as List).map((e) => (e as num).toDouble()).toList(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'model_version': modelVersion, 't': vector};
}

class FaceGuardPack {
  final String version;
  final Uint8List key;
  final int validUntilUtcMs;
  final List<FaceGuardTemplate> templates;

  const FaceGuardPack({required this.version, required this.key, required this.validUntilUtcMs, required this.templates});

  factory FaceGuardPack.fromJson(Map<String, dynamic> j) => FaceGuardPack(
        version: j['version'] as String,
        key: base64Decode(j['key'] as String),
        validUntilUtcMs: (j['valid_until_utc_ms'] as num).toInt(),
        templates: (j['templates'] as List? ?? const [])
            .map((e) => FaceGuardTemplate.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'key': base64Encode(key),
        'valid_until_utc_ms': validUntilUtcMs,
        'templates': templates.map((t) => t.toJson()).toList(),
      };

  bool isValidAt(int utcMs) => version == 'fg1' && utcMs <= validUntilUtcMs;

  FaceGuardTemplate? templateOf(int id) {
    for (final t in templates) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// The keyed transform: signed permutation, then two Householder reflections.
class FaceGuardTransform {
  static Future<List<double>> apply(Uint8List key, List<double> x) async {
    final n = x.length;
    if (n == 0) return const [];
    final rng = _Stream(key, n);

    final perm = List<int>.generate(n, (i) => i);
    for (var i = n - 1; i > 0; i--) {
      final j = await rng.next() % (i + 1);
      final t = perm[i];
      perm[i] = perm[j];
      perm[j] = t;
    }

    final y = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final sign = (await rng.next() & 1) == 1 ? -1.0 : 1.0;
      y[i] = sign * x[perm[i]];
    }

    for (var r = 0; r < 2; r++) {
      final v = List<double>.filled(n, 0);
      var norm = 0.0;
      for (var i = 0; i < n; i++) {
        v[i] = (await rng.next() / 4294967296.0) * 2.0 - 1.0;
        norm += v[i] * v[i];
      }
      norm = math.sqrt(norm);
      if (norm == 0) continue;
      var dot = 0.0;
      for (var i = 0; i < n; i++) {
        v[i] /= norm;
        dot += v[i] * y[i];
      }
      for (var i = 0; i < n; i++) {
        y[i] -= 2.0 * dot * v[i];
      }
    }
    return y;
  }
}

class _Stream {
  final Uint8List key;
  final int n;
  final _hmac = Hmac.sha256();
  final List<int> _buffer = [];
  int _block = 0;

  _Stream(this.key, this.n);

  Future<int> next() async {
    if (_buffer.isEmpty) {
      final mac = await _hmac.calculateMac(utf8.encode('$n|$_block'), secretKey: SecretKey(key));
      final b = ByteData.sublistView(Uint8List.fromList(mac.bytes));
      for (var i = 0; i < 8; i++) {
        _buffer.add(b.getUint32(i * 4, Endian.big));
      }
      _block++;
    }
    return _buffer.removeAt(0);
  }
}

enum PeerVerdictKind {
  /// The live face is the chosen friend's: attendance is recorded.
  verified,

  /// A supervisor recorded a child with no enrolled face: waits for another supervisor.
  needsCosign,

  /// Nothing is saved; [PeerVerdict.message] says why.
  blocked,
}

class PeerVerdict {
  final PeerVerdictKind kind;
  final String? message;
  final double? similarity;

  const PeerVerdict._(this.kind, this.message, this.similarity);

  const PeerVerdict.verified(double similarity) : this._(PeerVerdictKind.verified, null, similarity);
  const PeerVerdict.needsCosign() : this._(PeerVerdictKind.needsCosign, null, null);
  const PeerVerdict.blocked(String message) : this._(PeerVerdictKind.blocked, message, null);

  bool get isBlocked => kind == PeerVerdictKind.blocked;
}

/// The phone's decision. Every cut-off here is a little stricter than the server's, so a
/// face the phone accepts offline is also accepted when it syncs.
class PeerFaceVerifier {
  /// Same liveness floor as the server (0.65) plus a little headroom.
  static const minLiveness = 0.67;

  /// Extra similarity the phone demands over the server's thresholds (covers rounding).
  static const safety = 0.01;

  /// Server: a rival within 0.05 of the friend is ambiguous. The phone uses 0.06.
  static const ambiguityMargin = 0.06;

  static Future<PeerVerdict> verify({
    required FaceGuardPack? pack,
    required int nowUtcMs,
    required int targetId,
    required String targetName,
    required int recorderId,
    required bool asSupervisor,
    required List<double> probe,
    required double liveness,
    required String probeModel,
    bool serverCanVerify = false,
    List<double>? ownLocalCentroid,
  }) async {
    final spec = FaceModelSpec.of(probeModel);

    if (liveness < minLiveness) {
      return const PeerVerdict.blocked('لم نتأكد أن الوجه حيّ — اطلب من صديقك النظر للكاميرا واتباع التعليمات');
    }
    if (ownLocalCentroid != null &&
        ownLocalCentroid.length == probe.length &&
        FaceGeometry.cosine(probe, ownLocalCentroid) >= spec.duplicate - safety) {
      return const PeerVerdict.blocked('هذا وجهك أنت! وجّه الكاميرا إلى وجه صديقك');
    }

    if (pack == null || !pack.isValidAt(nowUtcMs)) {
      if (asSupervisor || serverCanVerify) return const PeerVerdict.needsCosign();
      return const PeerVerdict.blocked('بيانات التحقق قديمة — افتح التطبيق مرة وأنت متصل بالإنترنت ثم أعد المحاولة');
    }

    final target = pack.templateOf(targetId);
    if (target == null) {
      if (asSupervisor || serverCanVerify) return const PeerVerdict.needsCosign();
      return PeerVerdict.blocked('$targetName لم يسجّل وجهه بعد، فلا يمكن التحقق منه');
    }
    if (target.modelVersion != probeModel || target.vector.length != probe.length) {
      return PeerVerdict.blocked('لا يمكن مقارنة وجه $targetName على هذا الهاتف — يحتاج أن يعيد تسجيل وجهه');
    }

    final t = await FaceGuardTransform.apply(pack.key, probe);

    // Recorder's own face as the server stores it.
    final own = pack.templateOf(recorderId);
    if (own != null && own.modelVersion == probeModel && own.vector.length == t.length) {
      if (FaceGeometry.cosine(t, own.vector) >= spec.duplicate - safety) {
        return const PeerVerdict.blocked('هذا وجهك أنت! وجّه الكاميرا إلى وجه صديقك');
      }
    }

    final sim = FaceGeometry.cosine(t, target.vector);
    if (sim < spec.match + safety) {
      return PeerVerdict.blocked('هذا ليس وجه $targetName — لم يُسجَّل شيء');
    }

    for (final other in pack.templates) {
      if (other.id == targetId || other.id == recorderId) continue;
      if (other.modelVersion != probeModel || other.vector.length != t.length) continue;
      final s = FaceGeometry.cosine(t, other.vector);
      if (s >= spec.match - safety && s >= sim - ambiguityMargin) {
        return PeerVerdict.blocked('الوجه يشبه عضواً آخر في المسجد — لم يُسجَّل شيء، أعد المسح بإضاءة أوضح');
      }
    }
    return PeerVerdict.verified(sim);
  }
}
