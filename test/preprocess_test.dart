import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumos/detection/preprocess.dart';
import 'package:lumos/detection/tensor_codec.dart';

void main() {
  group('preprocessFrame', () {
    test('uniform grey YUV frame becomes grey RGB with 114 padding', () {
      const w = 64, h = 48;
      final frame = CameraFrame(
        width: w,
        height: h,
        format: FrameFormat.yuv420,
        rotation: 0,
        planes: [
          FramePlane(Uint8List(w * h)..fillRange(0, w * h, 100), w, 1),
          // Interleaved chroma (pixelStride 2), as on most Android devices.
          FramePlane(Uint8List(w * h ~/ 2)..fillRange(0, w * h ~/ 2, 128), w, 2),
          FramePlane(Uint8List(w * h ~/ 2)..fillRange(0, w * h ~/ 2, 128), w, 2),
        ],
      );
      const size = 32;
      final rgb = Uint8List(size * size * 3);
      final lb = preprocessFrame(frame, size, rgb);
      expect(lb.padX, 0);
      expect(lb.padY, 4); // 64x48 -> 32x24, centred vertically
      int px(int x, int y, int c) => rgb[(y * size + x) * 3 + c];
      expect([px(0, 0, 0), px(0, 0, 1), px(0, 0, 2)], [114, 114, 114]);
      expect([px(10, 10, 0), px(10, 10, 1), px(10, 10, 2)], [100, 100, 100]);
    });

    test('rotation 90 turns a landscape sensor frame upright', () {
      // 4x2 BGRA sensor frame; only the top-left sensor pixel is red.
      const w = 4, h = 2;
      final bytes = Uint8List(w * h * 4);
      bytes[2] = 255; // R of sensor (0, 0)
      final frame = CameraFrame(
        width: w,
        height: h,
        format: FrameFormat.bgra8888,
        rotation: 90,
        planes: [FramePlane(bytes, w * 4, 4)],
      );
      expect(frame.uprightWidth, 2);
      expect(frame.uprightHeight, 4);
      const size = 4;
      final rgb = Uint8List(size * size * 3);
      final lb = preprocessFrame(frame, size, rgb);
      // Upright 2x4 fits as 2x4 with padX 1.
      expect(lb.padX, 1);
      // Rotating 90 degrees clockwise moves sensor (0,0) to the top-right.
      int red(int x, int y) => rgb[(y * size + x) * 3];
      expect(red(lb.padX + 1, 0), 255);
      expect(red(lb.padX, 0), 0);
    });
  });

  group('TensorCodec', () {
    test('float input is RGB / 255', () {
      final codec = TensorCodec(
          inputKind: TensorKind.float32, outputKind: TensorKind.float32);
      final out = Uint8List(3 * 4);
      codec.encodeInput(Uint8List.fromList([0, 255, 51]), out);
      expect(out.buffer.asFloat32List(),
          [0.0, 1.0, closeTo(0.2, 1e-6)]);
    });

    test('int8 input uses the tensor quantisation params', () {
      final codec = TensorCodec(
        inputKind: TensorKind.int8,
        outputKind: TensorKind.int8,
        inputScale: 1 / 255,
        inputZeroPoint: -128,
      );
      final out = Uint8List(3);
      codec.encodeInput(Uint8List.fromList([0, 255, 128]), out);
      expect(out.buffer.asInt8List(), [-128, 127, 0]);
    });

    test('uint8 output is dequantised', () {
      final codec = TensorCodec(
        inputKind: TensorKind.float32,
        outputKind: TensorKind.uint8,
        outputScale: 0.5,
        outputZeroPoint: 10,
      );
      expect(codec.decodeOutput(Uint8List.fromList([10, 12, 0])),
          [0.0, 1.0, -5.0]);
    });
  });
}
