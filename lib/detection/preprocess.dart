import 'dart:typed_data';

import 'letterbox.dart';

/// Pixel layout of a camera frame.
enum FrameFormat {
  /// Android: three planes Y, U, V (U/V may be interleaved, pixelStride 2).
  yuv420,

  /// iOS: one plane, 4 bytes per pixel, B G R A.
  bgra8888,
}

/// One image plane copied out of a `CameraImage`.
class FramePlane {
  const FramePlane(this.bytes, this.bytesPerRow, this.bytesPerPixel);

  final Uint8List bytes;
  final int bytesPerRow;
  final int bytesPerPixel;
}

/// A camera frame as plain data, safe to send to another isolate.
///
/// [width] and [height] are the sensor dimensions; [rotation] (0, 90, 180 or
/// 270, clockwise) is how far the frame must be rotated to appear upright.
class CameraFrame {
  const CameraFrame({
    required this.width,
    required this.height,
    required this.format,
    required this.planes,
    required this.rotation,
  });

  final int width;
  final int height;
  final FrameFormat format;
  final List<FramePlane> planes;
  final int rotation;

  bool get isRotatedSideways => rotation == 90 || rotation == 270;
  int get uprightWidth => isRotatedSideways ? height : width;
  int get uprightHeight => isRotatedSideways ? width : height;
}

/// Grey value Ultralytics uses for letterbox padding.
const int letterboxPadValue = 114;

/// Converts [frame] to an upright, letterboxed RGB image of
/// `inputSize x inputSize` and writes it into [rgbOut] (HWC, 3 bytes per
/// pixel). Returns the letterbox geometry used, for mapping boxes back.
///
/// Colour conversion, rotation and resizing happen in one nearest-neighbour
/// pass so each output pixel touches the source exactly once.
Letterbox preprocessFrame(CameraFrame frame, int inputSize, Uint8List rgbOut) {
  assert(rgbOut.length == inputSize * inputSize * 3);
  final lb =
      Letterbox.compute(frame.uprightWidth, frame.uprightHeight, inputSize);
  rgbOut.fillRange(0, rgbOut.length, letterboxPadValue);

  final sw = frame.width;
  final sh = frame.height;
  final rotation = frame.rotation;
  final invScale = 1.0 / lb.scale;

  // Precompute the source (sensor) coordinate for each output column / row
  // of the content area, in upright space.
  final ux = Int32List(lb.contentWidth);
  for (var x = 0; x < lb.contentWidth; x++) {
    ux[x] = ((x + 0.5) * invScale).toInt().clamp(0, frame.uprightWidth - 1);
  }
  final uy = Int32List(lb.contentHeight);
  for (var y = 0; y < lb.contentHeight; y++) {
    uy[y] = ((y + 0.5) * invScale).toInt().clamp(0, frame.uprightHeight - 1);
  }

  final isYuv = frame.format == FrameFormat.yuv420;
  final p0 = frame.planes[0];
  final yBytes = p0.bytes;
  final yRow = p0.bytesPerRow;
  final yPix = isYuv ? 1 : p0.bytesPerPixel;
  Uint8List? uBytes, vBytes;
  var uvRow = 0, uvPix = 1;
  if (isYuv) {
    uBytes = frame.planes[1].bytes;
    vBytes = frame.planes[2].bytes;
    uvRow = frame.planes[1].bytesPerRow;
    uvPix = frame.planes[1].bytesPerPixel;
  }

  for (var y = 0; y < lb.contentHeight; y++) {
    var o = ((y + lb.padY) * inputSize + lb.padX) * 3;
    final uY = uy[y];
    for (var x = 0; x < lb.contentWidth; x++) {
      final uX = ux[x];
      // Upright (uX, uY) -> sensor (sx, sy).
      int sx, sy;
      switch (rotation) {
        case 90:
          sx = uY;
          sy = sh - 1 - uX;
        case 180:
          sx = sw - 1 - uX;
          sy = sh - 1 - uY;
        case 270:
          sx = sw - 1 - uY;
          sy = uX;
        default:
          sx = uX;
          sy = uY;
      }

      int r, g, b;
      if (isYuv) {
        final yv = yBytes[sy * yRow + sx];
        final uvIndex = (sy >> 1) * uvRow + (sx >> 1) * uvPix;
        final u = uBytes![uvIndex] - 128;
        final v = vBytes![uvIndex] - 128;
        // BT.601 full-range, integer approximation.
        r = yv + ((1436 * v) >> 10);
        g = yv - ((352 * u + 731 * v) >> 10);
        b = yv + ((1815 * u) >> 10);
      } else {
        final i = sy * yRow + sx * yPix;
        b = yBytes[i];
        g = yBytes[i + 1];
        r = yBytes[i + 2];
      }
      rgbOut[o++] = r < 0 ? 0 : (r > 255 ? 255 : r);
      rgbOut[o++] = g < 0 ? 0 : (g > 255 ? 255 : g);
      rgbOut[o++] = b < 0 ? 0 : (b > 255 ? 255 : b);
    }
  }
  return lb;
}
