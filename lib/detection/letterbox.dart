import 'dart:math' as math;

/// Geometry of an aspect-preserving resize of a [srcWidth] x [srcHeight]
/// image into a square [inputSize] x [inputSize] model input, with the
/// remaining border padded (the same "letterbox" Ultralytics uses).
class Letterbox {
  Letterbox._(this.srcWidth, this.srcHeight, this.inputSize, this.scale,
      this.padX, this.padY, this.contentWidth, this.contentHeight);

  factory Letterbox.compute(int srcWidth, int srcHeight, int inputSize) {
    final scale = math.min(inputSize / srcWidth, inputSize / srcHeight);
    final contentW = (srcWidth * scale).round();
    final contentH = (srcHeight * scale).round();
    final padX = (inputSize - contentW) ~/ 2;
    final padY = (inputSize - contentH) ~/ 2;
    return Letterbox._(
        srcWidth, srcHeight, inputSize, scale, padX, padY, contentW, contentH);
  }

  final int srcWidth;
  final int srcHeight;
  final int inputSize;

  /// Model-input pixels per source pixel.
  final double scale;

  /// Left / top padding in model-input pixels.
  final int padX;
  final int padY;

  /// Size of the resized image inside the padded square.
  final int contentWidth;
  final int contentHeight;

  /// Maps an x coordinate in model-input pixels to a normalised [0, 1]
  /// coordinate in the source image, clamped to the image.
  double toSourceX(double x) =>
      (((x - padX) / scale) / srcWidth).clamp(0.0, 1.0);

  /// Maps a y coordinate in model-input pixels to a normalised [0, 1]
  /// coordinate in the source image, clamped to the image.
  double toSourceY(double y) =>
      (((y - padY) / scale) / srcHeight).clamp(0.0, 1.0);
}
