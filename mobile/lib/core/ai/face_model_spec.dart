/// Per-model decision thresholds (cosine similarity of L2-normalised vectors).
///
/// Vectors are only ever compared with vectors of the same [version]. Keep these in
/// step with `CryptoEnvelopeService::FACE_MODELS` on the server.
class FaceModelSpec {
  final String version;

  /// Live face vs the account's own enrolled face: at or above → same person.
  final double match;

  /// Face vs another account's face: at or above → treated as the same person
  /// (duplicate account, or the recorder pointing the camera at themself).
  final double duplicate;

  /// Frames inside one liveness challenge must all be this similar, so the face that
  /// starts the challenge is the face that finishes it.
  final double consistency;

  /// True for a learned recognition model (strong identity), false for the geometric fallback.
  final bool learned;

  const FaceModelSpec(
    this.version, {
    required this.match,
    required this.duplicate,
    required this.consistency,
    required this.learned,
  });

  /// OpenCV Zoo SFace (Apache-2.0), int8, flip-averaged 128-d embedding.
  /// OpenCV's balanced LFW threshold is 0.363; enrolment and probes here are averages
  /// of several aligned frontal frames, so genuine scores sit well above it and we can
  /// afford stricter cut-offs that keep false accepts rare.
  static const sface = FaceModelSpec(
    'sface_2021dec_int8_flip',
    match: 0.40,
    duplicate: 0.48,
    consistency: 0.45,
    learned: true,
  );

  /// On-device geometric descriptor used when no recognition model is bundled.
  /// Different people already score high with it, hence the very strict values.
  static const geometry = FaceModelSpec(
    'mlkit_geometry_v1',
    match: 0.95,
    duplicate: 0.985,
    consistency: 0.95,
    learned: false,
  );

  /// Vectors from an older learned model (kept only so old enrolments still compare).
  static const _legacyLearned = FaceModelSpec('legacy', match: 0.58, duplicate: 0.72, consistency: 0.5, learned: true);

  static FaceModelSpec of(String? version) {
    if (version == null) return _legacyLearned;
    if (version.startsWith('sface_')) return sface;
    if (version.startsWith('mlkit_geometry')) return geometry;
    return _legacyLearned;
  }
}
