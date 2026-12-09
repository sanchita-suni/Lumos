import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../detection/preprocess.dart';

/// Owns the back camera and turns its image stream into [CameraFrame]s.
///
/// Only one frame is processed at a time: while the handler for a frame is
/// still running, newer frames are dropped instead of queued, so latency
/// never builds up.
class CameraService {
  CameraController? _controller;
  bool _busy = false;
  int droppedFrames = 0;

  CameraController? get controller => _controller;
  bool get isInitialized => _controller?.value.isInitialized ?? false;
  bool get isStreaming => _controller?.value.isStreamingImages ?? false;

  Future<void> init() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) throw CameraException('NoCamera', 'No camera found');
    final back = cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      back,
      // 480p is plenty for a 320x320 model and keeps conversion cheap.
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    await controller.initialize();
    _controller = controller;
  }

  /// Starts streaming; [onFrame] is called with at most one frame in flight.
  Future<void> start(Future<void> Function(CameraFrame frame) onFrame) async {
    final controller = _controller;
    if (controller == null || controller.value.isStreamingImages) return;
    final rotation = controller.description.sensorOrientation;
    droppedFrames = 0;
    await controller.startImageStream((image) async {
      if (_busy) {
        droppedFrames++;
        return;
      }
      final frame = _toFrame(image, rotation);
      if (frame == null) return;
      _busy = true;
      try {
        await onFrame(frame);
      } catch (e) {
        if (kDebugMode) debugPrint('Frame handler error: $e');
      } finally {
        _busy = false;
      }
    });
  }

  Future<void> stop() async {
    final controller = _controller;
    if (controller != null && controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
    _busy = false;
  }

  Future<void> dispose() async {
    // Detach first so a second lifecycle event cannot dispose it twice.
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    if (controller.value.isStreamingImages) await controller.stopImageStream();
    _busy = false;
    await controller.dispose();
  }

  static CameraFrame? _toFrame(CameraImage image, int rotation) {
    final FrameFormat format;
    switch (image.format.group) {
      case ImageFormatGroup.yuv420:
        if (image.planes.length < 3) return null;
        format = FrameFormat.yuv420;
      case ImageFormatGroup.bgra8888:
        format = FrameFormat.bgra8888;
      default:
        return null;
    }
    return CameraFrame(
      width: image.width,
      height: image.height,
      format: format,
      rotation: rotation,
      planes: [
        for (final p in image.planes)
          FramePlane(
            p.bytes,
            p.bytesPerRow,
            p.bytesPerPixel ?? (format == FrameFormat.bgra8888 ? 4 : 1),
          ),
      ],
    );
  }
}
