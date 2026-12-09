import 'dart:typed_data';

import 'yolo_decoder.dart' show dequantize;

/// Element type of a model input or output tensor.
enum TensorKind { float32, int8, uint8 }

/// Converts between RGB bytes / raw tensor bytes and what the model expects.
///
/// YOLOv8 is trained on RGB in [0, 1]. A float32 model takes that directly;
/// an INT8 / UINT8 model takes `round(x / scale) + zeroPoint` using the input
/// tensor's quantisation parameters. Because inputs are 8-bit pixels, the
/// mapping is precomputed as a 256-entry lookup table.
class TensorCodec {
  TensorCodec({
    required this.inputKind,
    required this.outputKind,
    this.inputScale = 0,
    this.inputZeroPoint = 0,
    this.outputScale = 0,
    this.outputZeroPoint = 0,
  }) {
    switch (inputKind) {
      case TensorKind.float32:
        _floatLut = Float32List.fromList(
            List<double>.generate(256, (v) => v / 255.0));
      case TensorKind.int8:
      case TensorKind.uint8:
        final lo = inputKind == TensorKind.int8 ? -128 : 0;
        final hi = inputKind == TensorKind.int8 ? 127 : 255;
        _quantLut = Int32List.fromList(List<int>.generate(256, (v) {
          final q = (v / 255.0 / inputScale).round() + inputZeroPoint;
          return q < lo ? lo : (q > hi ? hi : q);
        }));
    }
  }

  final TensorKind inputKind;
  final TensorKind outputKind;
  final double inputScale;
  final int inputZeroPoint;
  final double outputScale;
  final int outputZeroPoint;

  late final Float32List _floatLut;
  late final Int32List _quantLut;

  /// Bytes per element of the input tensor.
  int get inputElementSize => inputKind == TensorKind.float32 ? 4 : 1;

  /// Encodes HWC RGB bytes into the raw byte buffer of the input tensor.
  void encodeInput(Uint8List rgb, Uint8List tensorBytes) {
    assert(tensorBytes.length == rgb.length * inputElementSize);
    switch (inputKind) {
      case TensorKind.float32:
        final f = tensorBytes.buffer.asFloat32List(
            tensorBytes.offsetInBytes, rgb.length);
        for (var i = 0; i < rgb.length; i++) {
          f[i] = _floatLut[rgb[i]];
        }
      case TensorKind.int8:
        final q = tensorBytes.buffer.asInt8List(
            tensorBytes.offsetInBytes, rgb.length);
        for (var i = 0; i < rgb.length; i++) {
          q[i] = _quantLut[rgb[i]];
        }
      case TensorKind.uint8:
        for (var i = 0; i < rgb.length; i++) {
          tensorBytes[i] = _quantLut[rgb[i]];
        }
    }
  }

  /// Decodes the raw bytes of the output tensor into floats, dequantising
  /// INT8 / UINT8 outputs.
  Float32List decodeOutput(Uint8List tensorBytes) {
    switch (outputKind) {
      case TensorKind.float32:
        // Copy: the interpreter reuses its buffer on the next invoke.
        return Float32List.fromList(tensorBytes.buffer.asFloat32List(
            tensorBytes.offsetInBytes, tensorBytes.lengthInBytes ~/ 4));
      case TensorKind.int8:
        return dequantize(
            tensorBytes.buffer.asInt8List(
                tensorBytes.offsetInBytes, tensorBytes.lengthInBytes),
            outputScale,
            outputZeroPoint);
      case TensorKind.uint8:
        return dequantize(tensorBytes, outputScale, outputZeroPoint);
    }
  }
}
