import 'dart:math' as math;
import 'dart:typed_data';

import 'detection.dart';
import 'letterbox.dart';

/// Decodes the raw output of a YOLOv8 detection head exported to TFLite.
///
/// YOLOv8 emits one tensor of shape `[1, 4 + numClasses, numAnchors]`
/// (channels-first). For each anchor the first four channels are the box
/// centre x, centre y, width and height; the remaining channels are
/// per-class scores that are already sigmoid-activated (there is no separate
/// objectness score as in YOLOv5). Some converters emit the transposed
/// layout `[1, numAnchors, 4 + numClasses]`; both are supported.
///
/// Ultralytics' TFLite export normalises box coordinates to [0, 1] of the
/// model input size; set [boxesNormalized] to false for models that emit
/// coordinates in input pixels.
class YoloDecoder {
  YoloDecoder({
    required this.labels,
    this.confidenceThreshold = 0.4,
    this.iouThreshold = 0.45,
    this.maxDetections = 50,
    this.boxesNormalized = true,
  });

  final List<String> labels;
  final double confidenceThreshold;
  final double iouThreshold;
  final int maxDetections;
  final bool boxesNormalized;

  int get numClasses => labels.length;

  /// Decodes [output] (the flattened output tensor, already dequantised to
  /// float) whose shape is [shape], and maps boxes back to the source frame
  /// described by [letterbox].
  List<Detection> decode(
    Float32List output,
    List<int> shape,
    Letterbox letterbox,
  ) {
    final layout = OutputLayout.fromShape(shape, numClasses);
    final n = layout.numAnchors;
    final channelsFirst = layout.channelsFirst;
    final channels = 4 + numClasses;
    final coordScale = boxesNormalized ? letterbox.inputSize.toDouble() : 1.0;

    // value(channel, anchor) for either layout.
    double at(int c, int i) =>
        channelsFirst ? output[c * n + i] : output[i * channels + c];

    final candidates = <Detection>[];
    for (var i = 0; i < n; i++) {
      var bestClass = -1;
      var bestScore = confidenceThreshold;
      for (var c = 0; c < numClasses; c++) {
        final s = at(4 + c, i);
        if (s >= bestScore) {
          bestScore = s;
          bestClass = c;
        }
      }
      if (bestClass < 0) continue;

      final cx = at(0, i) * coordScale;
      final cy = at(1, i) * coordScale;
      final w = at(2, i) * coordScale;
      final h = at(3, i) * coordScale;

      // Boxes stay in model-input pixels until after NMS, like Ultralytics.
      candidates.add(Detection(
        classId: bestClass,
        label: labels[bestClass],
        score: bestScore,
        left: cx - w / 2,
        top: cy - h / 2,
        right: cx + w / 2,
        bottom: cy + h / 2,
      ));
    }

    final kept = nonMaxSuppression(
      candidates,
      iouThreshold: iouThreshold,
      maxDetections: maxDetections,
    );

    // Undo the letterbox: input pixels -> normalised, clipped frame coords.
    final result = <Detection>[];
    for (final d in kept) {
      final left = letterbox.toSourceX(d.left);
      final top = letterbox.toSourceY(d.top);
      final right = letterbox.toSourceX(d.right);
      final bottom = letterbox.toSourceY(d.bottom);
      if (right <= left || bottom <= top) continue; // entirely in padding
      result.add(Detection(
        classId: d.classId,
        label: d.label,
        score: d.score,
        left: left,
        top: top,
        right: right,
        bottom: bottom,
      ));
    }
    return result;
  }
}

/// Where the anchor and channel axes are in a YOLOv8 output tensor.
class OutputLayout {
  const OutputLayout(this.numAnchors, {required this.channelsFirst});

  /// Accepts `[1, C, N]`, `[1, N, C]`, `[C, N]` or `[N, C]` where
  /// `C == 4 + numClasses`.
  factory OutputLayout.fromShape(List<int> shape, int numClasses) {
    final dims = shape.length == 3 && shape.first == 1
        ? shape.sublist(1)
        : List<int>.of(shape);
    final channels = 4 + numClasses;
    if (dims.length != 2) {
      throw ArgumentError('Unexpected YOLO output shape $shape');
    }
    if (dims[0] == channels) {
      return OutputLayout(dims[1], channelsFirst: true);
    }
    if (dims[1] == channels) {
      return OutputLayout(dims[0], channelsFirst: false);
    }
    throw ArgumentError(
        'Output shape $shape does not match $numClasses classes '
        '(expected a dimension of $channels)');
  }

  final int numAnchors;
  final bool channelsFirst;
}

/// Intersection-over-union of two boxes.
double iou(Detection a, Detection b) {
  final ix = math.max(0.0, math.min(a.right, b.right) - math.max(a.left, b.left));
  final iy = math.max(0.0, math.min(a.bottom, b.bottom) - math.max(a.top, b.top));
  final inter = ix * iy;
  final union = a.area + b.area - inter;
  return union <= 0 ? 0.0 : inter / union;
}

/// Greedy per-class non-maximum suppression.
///
/// Boxes are only suppressed by higher-scoring boxes of the *same* class, so
/// a person standing in front of a car keeps both detections. The result is
/// sorted by descending score and truncated to [maxDetections].
List<Detection> nonMaxSuppression(
  List<Detection> detections, {
  required double iouThreshold,
  int maxDetections = 100,
}) {
  // Quantised models produce many exactly-equal scores. Break ties by input
  // order (anchor index) so results are deterministic: Dart's sort is not
  // guaranteed to be stable.
  int byScoreThenIndex((int, Detection) a, (int, Detection) b) {
    final c = b.$2.score.compareTo(a.$2.score);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  }

  final byClass = <int, List<(int, Detection)>>{};
  for (var i = 0; i < detections.length; i++) {
    final d = detections[i];
    byClass.putIfAbsent(d.classId, () => []).add((i, d));
  }

  final kept = <(int, Detection)>[];
  for (final group in byClass.values) {
    group.sort(byScoreThenIndex);
    final selected = <(int, Detection)>[];
    for (final entry in group) {
      if (selected.every((s) => iou(s.$2, entry.$2) <= iouThreshold)) {
        selected.add(entry);
      }
    }
    kept.addAll(selected);
  }

  kept.sort(byScoreThenIndex);
  final top = kept.length > maxDetections ? kept.sublist(0, maxDetections) : kept;
  return [for (final e in top) e.$2];
}

/// Converts a quantised tensor buffer to floats: `(q - zeroPoint) * scale`.
Float32List dequantize(List<int> quantized, double scale, int zeroPoint) {
  final out = Float32List(quantized.length);
  for (var i = 0; i < quantized.length; i++) {
    out[i] = (quantized[i] - zeroPoint) * scale;
  }
  return out;
}
