import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../config.dart';
import '../detection/detection.dart';
import '../detection/preprocess.dart';
import '../detection/tensor_codec.dart';
import '../detection/yolo_decoder.dart';

/// Static facts about the loaded model, reported once at start-up.
class ModelInfo {
  const ModelInfo({
    required this.inputSize,
    required this.inputKind,
    required this.outputKind,
    required this.outputShape,
  });

  final int inputSize;
  final TensorKind inputKind;
  final TensorKind outputKind;
  final List<int> outputShape;

  @override
  String toString() => 'input ${inputSize}x$inputSize ${inputKind.name}, '
      'output ${outputKind.name} $outputShape';
}

/// Runs YOLOv8 TFLite inference on a background isolate.
///
/// The worker isolate owns the interpreter and does the whole per-frame
/// pipeline (YUV -> RGB + letterbox, quantise, invoke, dequantise, decode,
/// NMS), so the UI isolate only copies frame planes and receives a short
/// list of detections back.
class DetectorService {
  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  final _pending = <int, Completer<DetectionResult>>{};
  int _nextId = 0;

  ModelInfo? modelInfo;
  List<String> labels = const [];

  bool get isReady => _toWorker != null;

  /// Loads the model and labels from assets and starts the worker.
  Future<ModelInfo> start() async {
    if (isReady) return modelInfo!;
    final modelData = await rootBundle.load(LumosConfig.modelAsset);
    final labelText = await rootBundle.loadString(LumosConfig.labelsAsset);
    labels = labelText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);

    final fromWorker = ReceivePort();
    _fromWorker = fromWorker;
    final ready = Completer<ModelInfo>();

    fromWorker.listen((message) {
      if (message is _WorkerReady) {
        _toWorker = message.sendPort;
        modelInfo = message.info;
        ready.complete(message.info);
      } else if (message is _WorkerError) {
        final error = StateError(message.message);
        if (!ready.isCompleted) ready.completeError(error);
        _pending.remove(message.requestId)?.completeError(error);
      } else if (message is _WorkerResult) {
        _pending.remove(message.requestId)?.complete(message.result);
      }
    });

    _isolate = await Isolate.spawn(
      _workerMain,
      _WorkerConfig(
        replyTo: fromWorker.sendPort,
        model: TransferableTypedData.fromList([
          modelData.buffer
              .asUint8List(modelData.offsetInBytes, modelData.lengthInBytes)
        ]),
        labels: labels,
        threads: LumosConfig.interpreterThreads,
        confidenceThreshold: LumosConfig.confidenceThreshold,
        iouThreshold: LumosConfig.iouThreshold,
        maxDetections: LumosConfig.maxDetections,
      ),
      debugName: 'lumos-detector',
    );
    return ready.future;
  }

  /// Runs detection on [frame]. The frame's planes are copied when sent, so
  /// the caller's `CameraImage` buffers may be recycled right after this call
  /// returns its future.
  Future<DetectionResult> detect(CameraFrame frame) {
    final port = _toWorker;
    if (port == null) {
      return Future.error(StateError('DetectorService not started'));
    }
    final id = _nextId++;
    final completer = Completer<DetectionResult>();
    _pending[id] = completer;
    port.send(_WorkerRequest(id, frame));
    return completer.future;
  }

  Future<void> dispose() async {
    _toWorker?.send(null);
    _toWorker = null;
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _fromWorker?.close();
    _fromWorker = null;
    for (final c in _pending.values) {
      c.completeError(StateError('DetectorService disposed'));
    }
    _pending.clear();
  }
}

// ---------------------------------------------------------------------------
// Worker isolate
// ---------------------------------------------------------------------------

class _WorkerConfig {
  const _WorkerConfig({
    required this.replyTo,
    required this.model,
    required this.labels,
    required this.threads,
    required this.confidenceThreshold,
    required this.iouThreshold,
    required this.maxDetections,
  });

  final SendPort replyTo;
  final TransferableTypedData model;
  final List<String> labels;
  final int threads;
  final double confidenceThreshold;
  final double iouThreshold;
  final int maxDetections;
}

class _WorkerReady {
  const _WorkerReady(this.sendPort, this.info);
  final SendPort sendPort;
  final ModelInfo info;
}

class _WorkerRequest {
  const _WorkerRequest(this.id, this.frame);
  final int id;
  final CameraFrame frame;
}

class _WorkerResult {
  const _WorkerResult(this.requestId, this.result);
  final int requestId;
  final DetectionResult result;
}

class _WorkerError {
  const _WorkerError(this.requestId, this.message);
  final int requestId;
  final String message;
}

TensorKind _kindOf(TensorType type) {
  switch (type) {
    case TensorType.float32:
      return TensorKind.float32;
    case TensorType.int8:
      return TensorKind.int8;
    case TensorType.uint8:
      return TensorKind.uint8;
    default:
      throw UnsupportedError('Unsupported tensor type $type');
  }
}

Future<void> _workerMain(_WorkerConfig config) async {
  final inbox = ReceivePort();
  final Interpreter interpreter;
  final TensorCodec codec;
  final YoloDecoder decoder;
  final int inputSize;
  final List<int> outputShape;

  try {
    final options = InterpreterOptions()..threads = config.threads;
    interpreter = Interpreter.fromBuffer(
      config.model.materialize().asUint8List(),
      options: options,
    );
    interpreter.allocateTensors();

    final input = interpreter.getInputTensor(0);
    final output = interpreter.getOutputTensor(0);
    inputSize = input.shape[1];
    outputShape = output.shape;
    codec = TensorCodec(
      inputKind: _kindOf(input.type),
      outputKind: _kindOf(output.type),
      inputScale: input.params.scale,
      inputZeroPoint: input.params.zeroPoint,
      outputScale: output.params.scale,
      outputZeroPoint: output.params.zeroPoint,
    );
    decoder = YoloDecoder(
      labels: config.labels,
      confidenceThreshold: config.confidenceThreshold,
      iouThreshold: config.iouThreshold,
      maxDetections: config.maxDetections,
    );
    // Validates that the output matches the label count.
    OutputLayout.fromShape(outputShape, config.labels.length);

    config.replyTo.send(_WorkerReady(
      inbox.sendPort,
      ModelInfo(
        inputSize: inputSize,
        inputKind: codec.inputKind,
        outputKind: codec.outputKind,
        outputShape: outputShape,
      ),
    ));
  } catch (e) {
    config.replyTo.send(_WorkerError(-1, 'Failed to load model: $e'));
    inbox.close();
    return;
  }

  final rgb = Uint8List(inputSize * inputSize * 3);
  final inputBytes = Uint8List(rgb.length * codec.inputElementSize);
  final sw = Stopwatch();

  await for (final message in inbox) {
    if (message == null) break; // shutdown
    final request = message as _WorkerRequest;
    try {
      sw
        ..reset()
        ..start();
      final letterbox = preprocessFrame(request.frame, inputSize, rgb);
      codec.encodeInput(rgb, inputBytes);
      interpreter.getInputTensor(0).data = inputBytes;
      final tPre = sw.elapsedMicroseconds;

      interpreter.invoke();
      final tInfer = sw.elapsedMicroseconds;

      final raw = codec.decodeOutput(interpreter.getOutputTensor(0).data);
      final detections = decoder.decode(raw, outputShape, letterbox);
      final tPost = sw.elapsedMicroseconds;

      config.replyTo.send(_WorkerResult(
        request.id,
        DetectionResult(
          detections: detections,
          preprocessMs: tPre / 1000,
          inferenceMs: (tInfer - tPre) / 1000,
          postprocessMs: (tPost - tInfer) / 1000,
        ),
      ));
    } catch (e, st) {
      if (kDebugMode) debugPrint('Detector error: $e\n$st');
      config.replyTo.send(_WorkerError(request.id, '$e'));
    }
  }

  interpreter.close();
  inbox.close();
}
