import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

enum VibeCategory {
  happy,
  sad,
  neutral,
  surprised,
  intense,
}

extension VibeCategoryExtension on VibeCategory {
  String get nameUpper => name.toUpperCase();

  String get label {
    switch (this) {
      case VibeCategory.happy:
        return 'Happy';
      case VibeCategory.sad:
        return 'Emotional & Calm';
      case VibeCategory.neutral:
        return 'Chill & Relax';
      case VibeCategory.surprised:
        return 'Trending & Fresh';
      case VibeCategory.intense:
        return 'Energetic & Mass';
    }
  }

  String get emoji {
    switch (this) {
      case VibeCategory.happy:
        return '😊';
      case VibeCategory.sad:
        return '🥺';
      case VibeCategory.neutral:
        return '😌';
      case VibeCategory.surprised:
        return '🤩';
      case VibeCategory.intense:
        return '🔥';
    }
  }

  String get detectedTitle {
    switch (this) {
      case VibeCategory.happy:
        return '$emoji Happy vibe detected';
      case VibeCategory.sad:
        return '$emoji Calm & Emotional vibe detected';
      case VibeCategory.neutral:
        return '$emoji Chill vibe detected';
      case VibeCategory.surprised:
        return '$emoji Excited vibe detected';
      case VibeCategory.intense:
        return '$emoji High-Energy vibe detected';
    }
  }
}

class VibeResult {
  final VibeCategory vibe;
  final String label;
  final String emoji;
  final double? smileProb;
  final double? leftEyeProb;
  final double? rightEyeProb;
  final double? headAngleX;

  const VibeResult({
    required this.vibe,
    required this.label,
    required this.emoji,
    this.smileProb,
    this.leftEyeProb,
    this.rightEyeProb,
    this.headAngleX,
  });

  @override
  String toString() => '$emoji ${vibe.nameUpper}';
}

/// Abstract interface so that on-device ML models (e.g. TFLite / MediaPipe)
/// can be swapped in without modifying any camera or UI code.
abstract class ExpressionClassifier {
  VibeResult? classify(Face face);
}

/// Lightweight heuristic classifier utilizing Google ML Kit facial landmarks and probabilities.
class HeuristicExpressionClassifier implements ExpressionClassifier {
  const HeuristicExpressionClassifier();

  @override
  VibeResult? classify(Face face) {
    final smile = face.smilingProbability;
    final leftEye = face.leftEyeOpenProbability;
    final rightEye = face.rightEyeOpenProbability;
    final headX = face.headEulerAngleX ?? 0.0; // pitch: positive = looking up, negative = looking down

    final avgEyeOpen = (leftEye != null && rightEye != null) ? (leftEye + rightEye) / 2.0 : 0.8;

    // 1. HAPPY: High smiling probability
    if (smile != null && smile >= 0.65) {
      return VibeResult(
        vibe: VibeCategory.happy,
        label: VibeCategory.happy.label,
        emoji: VibeCategory.happy.emoji,
        smileProb: smile,
        leftEyeProb: leftEye,
        rightEyeProb: rightEye,
        headAngleX: headX,
      );
    }

    // 2. SURPRISED: Very wide eyes with head tilted slightly up or low smile
    if (avgEyeOpen > 0.90 && headX > 6.0 && (smile == null || smile < 0.50)) {
      return VibeResult(
        vibe: VibeCategory.surprised,
        label: VibeCategory.surprised.label,
        emoji: VibeCategory.surprised.emoji,
        smileProb: smile,
        leftEyeProb: leftEye,
        rightEyeProb: rightEye,
        headAngleX: headX,
      );
    }

    // 3. INTENSE: Forward focused gaze, low smile, steady head
    if ((smile == null || smile < 0.25) && headX >= -5.0 && headX <= 8.0 && avgEyeOpen > 0.82) {
      return VibeResult(
        vibe: VibeCategory.intense,
        label: VibeCategory.intense.label,
        emoji: VibeCategory.intense.emoji,
        smileProb: smile,
        leftEyeProb: leftEye,
        rightEyeProb: rightEye,
        headAngleX: headX,
      );
    }

    // 4. SAD: Very low smile with head tilted down or lower eye openness
    if ((smile == null || smile < 0.18) && (headX < -7.0 || avgEyeOpen < 0.65)) {
      return VibeResult(
        vibe: VibeCategory.sad,
        label: VibeCategory.sad.label,
        emoji: VibeCategory.sad.emoji,
        smileProb: smile,
        leftEyeProb: leftEye,
        rightEyeProb: rightEye,
        headAngleX: headX,
      );
    }

    // 5. NEUTRAL: Calm, balanced expression
    return VibeResult(
      vibe: VibeCategory.neutral,
      label: VibeCategory.neutral.label,
      emoji: VibeCategory.neutral.emoji,
      smileProb: smile,
      leftEyeProb: leftEye,
      rightEyeProb: rightEye,
      headAngleX: headX,
    );
  }
}

/// Multi-frame temporal buffer requiring 4 consecutive matching vibe frames
/// to lock in a stable vibe result and avoid single-frame flickering.
class TemporalVibeStabilizer {
  final int requiredFrames;
  VibeCategory? _lastVibe;
  int _consecutiveCount = 0;

  TemporalVibeStabilizer({this.requiredFrames = 4});

  /// Feed the current frame's vibe. Returns non-null when [requiredFrames]
  /// consecutive matching vibes have been detected.
  VibeCategory? addSample(VibeCategory sample) {
    if (_lastVibe == sample) {
      _consecutiveCount++;
    } else {
      _lastVibe = sample;
      _consecutiveCount = 1;
    }

    if (_consecutiveCount >= requiredFrames) {
      return _lastVibe;
    }
    return null;
  }

  void reset() {
    _lastVibe = null;
    _consecutiveCount = 0;
  }

  int get currentConsecutive => _consecutiveCount;
  VibeCategory? get candidateVibe => _lastVibe;
}
