import 'dart:typed_data';

/// A tiny hand-built YOLOv8 output tensor for decoder / NMS tests.
///
/// 3 classes and 6 anchors, shape [1, 4 + 3, 6] (channels-first), with box
/// coordinates normalised to a 320x320 model input, exactly like the
/// Ultralytics TFLite export.
///
/// The source frame is an upright 480x640 (portrait) image, so the letterbox
/// is scale 0.5, content 240x320, padX 40, padY 0.
///
/// | anchor | box (cx, cy, w, h)       | person | car  | door | expected               |
/// |--------|--------------------------|--------|------|------|------------------------|
/// | 0      | 0.50, 0.50, 0.25, 0.50   | 0.90   | 0.05 | 0.01 | kept (person 0.90)     |
/// | 1      | 0.52, 0.50, 0.25, 0.50   | 0.80   | 0.02 | 0.01 | NMS-suppressed by 0    |
/// | 2      | 0.50, 0.52, 0.25, 0.50   | 0.10   | 0.70 | 0.02 | kept: other class      |
/// | 3      | 0.20, 0.20, 0.10, 0.10   | 0.05   | 0.05 | 0.30 | below threshold        |
/// | 4      | 0.05, 0.50, 0.05, 0.10   | 0.01   | 0.95 | 0.01 | entirely in padding    |
/// | 5      | 0.75, 0.25, 0.10, 0.10   | 0.55   | 0.60 | 0.01 | kept (car 0.60)        |
const fixtureLabels = ['person', 'car', 'door'];
const fixtureInputSize = 320;
const fixtureFrameWidth = 480;
const fixtureFrameHeight = 640;

const List<List<double>> fixtureAnchors = [
  // cx,   cy,   w,    h,    person, car,  door
  [0.50, 0.50, 0.25, 0.50, 0.90, 0.05, 0.01],
  [0.52, 0.50, 0.25, 0.50, 0.80, 0.02, 0.01],
  [0.50, 0.52, 0.25, 0.50, 0.10, 0.70, 0.02],
  [0.20, 0.20, 0.10, 0.10, 0.05, 0.05, 0.30],
  [0.05, 0.50, 0.05, 0.10, 0.01, 0.95, 0.01],
  [0.75, 0.25, 0.10, 0.10, 0.55, 0.60, 0.01],
];

const fixtureChannels = 4 + 3;
int get fixtureAnchorsCount => fixtureAnchors.length;

/// Shape [1, 7, 6], flattened channel-major.
Float32List fixtureChannelsFirst({double coordScale = 1}) {
  final n = fixtureAnchors.length;
  final out = Float32List(fixtureChannels * n);
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < fixtureChannels; c++) {
      out[c * n + i] = fixtureAnchors[i][c] * (c < 4 ? coordScale : 1);
    }
  }
  return out;
}

/// Shape [1, 6, 7], flattened anchor-major.
Float32List fixtureChannelsLast() {
  final n = fixtureAnchors.length;
  final out = Float32List(fixtureChannels * n);
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < fixtureChannels; c++) {
      out[i * fixtureChannels + c] = fixtureAnchors[i][c];
    }
  }
  return out;
}
