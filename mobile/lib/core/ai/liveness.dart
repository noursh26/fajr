import 'dart:math' as math;

/// One analysed camera frame, already converted to screen space.
/// [turn] is the head turn as the user SEES it in the mirrored preview:
/// negative = turned towards the screen's left, positive = towards the screen's right.
class FaceObservation {
  final int faceCount;
  final double yawAbs; // |head yaw| in degrees
  final double turn; // -1..1 signed (screen space)
  final double pitch; // degrees
  final double? leftEyeOpen;
  final double? rightEyeOpen;

  /// Face box centre and width, as fractions of the frame (0..1).
  final double centerX;
  final double centerY;
  final double widthFraction;

  /// Identity descriptor for this frame (empty when not computed).
  final List<double> descriptor;

  const FaceObservation({
    required this.faceCount,
    this.yawAbs = 0,
    this.turn = 0,
    this.pitch = 0,
    this.leftEyeOpen,
    this.rightEyeOpen,
    this.centerX = 0.5,
    this.centerY = 0.5,
    this.widthFraction = 0.5,
    this.descriptor = const [],
  });

  static const none = FaceObservation(faceCount: 0);
}

enum LivenessStep { center, turnLeft, turnRight, blink }

enum FaceIssue { none, noFace, multipleFaces, tooFar, tooClose, offCenter, notFacing, identityChanged }

enum LivenessPhase { running, success, timeout }

/// Active liveness challenge: centre the face → turn to one side → the other → blink.
/// Pure Dart (no camera) so it is fully unit-tested. Feed it observations with [onFrame].
class LivenessChallenge {
  final List<LivenessStep> steps;
  final Duration timeLimit;
  final int centerHoldFrames;
  final double turnThresholdDeg;

  /// Minimum similarity between the identity captured at the start (centring) and at the
  /// end (blink). Set once the recognition model is known; null disables the check.
  double? consistencyThreshold;

  static const _maxOpening = 6;
  static const _maxClosing = 4;
  final List<List<double>> _opening = [];
  final List<List<double>> _closing = [];
  bool _identityChanged = false;
  int _stepIndex = 0;
  int _hold = 0;
  bool _eyesWereOpen = false;
  double _stepProgress = 0;
  Duration _elapsed = Duration.zero;
  FaceIssue issue = FaceIssue.noFace;
  LivenessPhase phase = LivenessPhase.running;

  LivenessChallenge({
    List<LivenessStep>? steps,
    this.timeLimit = const Duration(seconds: 30),
    this.centerHoldFrames = 4,
    this.turnThresholdDeg = 20,
    math.Random? random,
    this.consistencyThreshold,
  }) : steps = steps ?? _randomOrder(random ?? math.Random());

  /// Centre first, then the two turns in random order (defeats pre-recorded videos), blink last.
  static List<LivenessStep> _randomOrder(math.Random r) {
    final turns = [LivenessStep.turnLeft, LivenessStep.turnRight]..shuffle(r);
    return [LivenessStep.center, ...turns, LivenessStep.blink];
  }

  LivenessStep? get currentStep => phase == LivenessPhase.running ? steps[_stepIndex] : null;
  int get completedSteps => phase == LivenessPhase.success ? steps.length : _stepIndex;

  /// 0..1 across the whole challenge (drives the progress ring).
  double get progress => phase == LivenessPhase.success ? 1 : (_stepIndex + _stepProgress.clamp(0, 1)) / steps.length;

  double get stepProgress => _stepProgress;

  List<List<double>> get descriptors => List.unmodifiable([..._opening, ..._closing]);

  /// Whether the current frame's identity descriptor is still useful (lets the analyzer
  /// skip the costly embedding while the user is turning their head).
  bool get wantsDescriptor {
    if (phase != LivenessPhase.running) return false;
    return switch (steps[_stepIndex]) {
      LivenessStep.center => _opening.length < _maxOpening,
      LivenessStep.blink => _closing.length < _maxClosing,
      _ => false,
    };
  }

  /// Wants frames from the end of the challenge too (identity must not change mid-way).
  bool get _needsClosing => consistencyThreshold != null && steps.contains(LivenessStep.blink);

  /// Liveness confidence from the active challenge (passive anti-spoof model may refine it).
  double get livenessScore => phase == LivenessPhase.success ? 0.92 : 0.0;

  /// Average of the frontal descriptors, L2-normalised — the account's face vector.
  List<double> get centroid => _mean(descriptors);

  static List<double> _mean(List<List<double>> vs) {
    if (vs.isEmpty) return const [];
    final dim = vs.first.length;
    final avg = List<double>.filled(dim, 0);
    for (final d in vs) {
      for (var i = 0; i < dim && i < d.length; i++) {
        avg[i] += d[i];
      }
    }
    final n = math.sqrt(avg.fold<double>(0, (s, v) => s + v * v));
    return n == 0 ? avg : avg.map((v) => v / n).toList();
  }

  bool _sameIdentityThroughout() {
    final t = consistencyThreshold;
    if (t == null) return true;
    final all = descriptors;
    final c = centroid;
    if (_opening.isNotEmpty && _closing.isNotEmpty && _cos(_mean(_opening), _mean(_closing)) < t) return false;
    return all.every((d) => _cos(d, c) >= t);
  }

  static double _cos(List<double> a, List<double> b) {
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < a.length && i < b.length; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    return na == 0 || nb == 0 ? 0 : dot / math.sqrt(na * nb);
  }

  /// Advance the clock (call with the time since the previous frame).
  void tick(Duration dt) {
    if (phase != LivenessPhase.running) return;
    _elapsed += dt;
    if (_elapsed >= timeLimit) phase = LivenessPhase.timeout;
  }

  Duration get remaining => timeLimit - _elapsed;

  FaceIssue _framing(FaceObservation o) {
    if (o.faceCount == 0) return FaceIssue.noFace;
    if (o.faceCount > 1) return FaceIssue.multipleFaces;
    if (o.widthFraction < 0.22) return FaceIssue.tooFar;
    if (o.widthFraction > 0.88) return FaceIssue.tooClose;
    if ((o.centerX - 0.5).abs() > 0.22 || (o.centerY - 0.5).abs() > 0.25) return FaceIssue.offCenter;
    return FaceIssue.none;
  }

  /// Process one frame. Returns true when the step changed (for haptics / announcements).
  bool onFrame(FaceObservation o) {
    if (phase != LivenessPhase.running) return false;
    issue = _framing(o);
    if (issue != FaceIssue.none) {
      if (steps[_stepIndex] == LivenessStep.center) {
        _hold = 0;
        _stepProgress = 0;
      }
      return false;
    }

    final step = steps[_stepIndex];
    switch (step) {
      case LivenessStep.center:
        if (o.yawAbs > 12 || o.pitch.abs() > 15) {
          issue = FaceIssue.notFacing;
          _hold = 0;
          _stepProgress = 0;
          return false;
        }
        _hold++;
        // Keep explaining why the challenge restarted until centring is done again.
        if (_identityChanged) issue = FaceIssue.identityChanged;
        if (o.descriptor.isNotEmpty && _opening.length < _maxOpening) _opening.add(o.descriptor);
        _stepProgress = _hold / centerHoldFrames;
        if (_hold >= centerHoldFrames) return _advance();
        return false;

      case LivenessStep.turnLeft:
      case LivenessStep.turnRight:
        final wantRight = step == LivenessStep.turnRight;
        final towards = wantRight ? o.turn > 0 : o.turn < 0;
        _stepProgress = towards ? (o.yawAbs / turnThresholdDeg).clamp(0, 1) : 0;
        if (towards && o.yawAbs >= turnThresholdDeg) return _advance();
        return false;

      case LivenessStep.blink:
        final l = o.leftEyeOpen;
        final r = o.rightEyeOpen;
        if (l == null || r == null) return false;
        if (l > 0.6 && r > 0.6) {
          // Only open-eyed frontal frames describe the face well.
          if (o.yawAbs <= 15 && o.descriptor.isNotEmpty && _closing.length < _maxClosing) _closing.add(o.descriptor);
          _eyesWereOpen = true;
          _stepProgress = 0.3;
        } else if (_eyesWereOpen && l < 0.3 && r < 0.3) {
          if (_needsClosing && _closing.isEmpty) {
            // No usable open-eyed frame yet: ask for another blink.
            _eyesWereOpen = false;
            return false;
          }
          return _advance();
        }
        return false;
    }
  }

  bool _advance() {
    if (steps[_stepIndex] == LivenessStep.center) _identityChanged = false;
    _hold = 0;
    _stepProgress = 0;
    _eyesWereOpen = false;
    if (_stepIndex >= steps.length - 1) {
      if (_opening.isEmpty && _closing.isEmpty) {
        // No usable frontal frame captured: repeat the centring step.
        _stepIndex = 0;
        return true;
      }
      if (!_sameIdentityThroughout()) {
        // A different face finished the challenge than started it: start over.
        _opening.clear();
        _closing.clear();
        _identityChanged = true;
        issue = FaceIssue.identityChanged;
        _stepIndex = 0;
        return true;
      }
      phase = LivenessPhase.success;
      return true;
    }
    _stepIndex++;
    return true;
  }

  /// Arabic instruction for the current state (what the user should do NOW).
  String get instruction {
    if (phase == LivenessPhase.success) return 'تم التحقق بنجاح';
    if (phase == LivenessPhase.timeout) return 'انتهى الوقت — حاول مرة أخرى';
    switch (issue) {
      case FaceIssue.noFace:
        return 'ضع وجهك داخل الإطار';
      case FaceIssue.multipleFaces:
        return 'يجب أن يظهر وجه واحد فقط';
      case FaceIssue.tooFar:
        return 'اقترب قليلاً من الكاميرا';
      case FaceIssue.tooClose:
        return 'ابتعد قليلاً عن الكاميرا';
      case FaceIssue.offCenter:
        return 'حرّك وجهك إلى منتصف الإطار';
      case FaceIssue.notFacing:
        return 'انظر مباشرة إلى الكاميرا';
      case FaceIssue.identityChanged:
        return 'تغيّر الوجه أثناء التحقق — ابدأ من جديد بوجه واحد';
      case FaceIssue.none:
        break;
    }
    return switch (steps[_stepIndex]) {
      LivenessStep.center => 'ممتاز، ابقَ ثابتاً لحظة…',
      LivenessStep.turnLeft => 'أدر رأسك ببطء نحو اليسار',
      LivenessStep.turnRight => 'أدر رأسك ببطء نحو اليمين',
      LivenessStep.blink => 'الآن، ارمش بعينيك',
    };
  }

  /// Two or three words for the line under the scan circle (the circle itself shows the rest).
  String get shortInstruction {
    if (phase == LivenessPhase.success) return 'تم';
    if (phase == LivenessPhase.timeout) return 'انتهى الوقت';
    switch (issue) {
      case FaceIssue.noFace:
        return 'ضع وجهك في الدائرة';
      case FaceIssue.multipleFaces:
        return 'وجه واحد فقط';
      case FaceIssue.tooFar:
        return 'اقترب قليلاً';
      case FaceIssue.tooClose:
        return 'ابتعد قليلاً';
      case FaceIssue.offCenter:
        return 'توسّط الدائرة';
      case FaceIssue.notFacing:
        return 'انظر للكاميرا';
      case FaceIssue.identityChanged:
        return 'وجه واحد من البداية';
      case FaceIssue.none:
        break;
    }
    return switch (steps[_stepIndex]) {
      LivenessStep.center => 'اثبت لحظة',
      LivenessStep.turnLeft => 'دُر لليسار',
      LivenessStep.turnRight => 'دُر لليمين',
      LivenessStep.blink => 'ارمش',
    };
  }
}
