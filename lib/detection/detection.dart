/// A single detected object.
///
/// Box coordinates are normalised to [0, 1] relative to the *upright* camera
/// frame (after sensor rotation), so they can be drawn over the preview and
/// used for left / ahead / right reasoning without knowing the frame size.
class Detection {
  const Detection({
    required this.classId,
    required this.label,
    required this.score,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final int classId;
  final String label;
  final double score;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
  double get area => width * height;

  @override
  String toString() =>
      'Detection($label ${score.toStringAsFixed(2)} '
      '[${left.toStringAsFixed(3)}, ${top.toStringAsFixed(3)}, '
      '${right.toStringAsFixed(3)}, ${bottom.toStringAsFixed(3)}])';
}

/// Detections for one frame plus timing, as returned by the detector isolate.
class DetectionResult {
  const DetectionResult({
    required this.detections,
    required this.preprocessMs,
    required this.inferenceMs,
    required this.postprocessMs,
  });

  final List<Detection> detections;
  final double preprocessMs;
  final double inferenceMs;
  final double postprocessMs;

  double get totalMs => preprocessMs + inferenceMs + postprocessMs;
}
