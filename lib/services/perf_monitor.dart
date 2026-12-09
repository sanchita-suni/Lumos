import '../detection/detection.dart';

/// Rolling FPS and latency statistics for the detection loop.
///
/// FPS counts frames that were actually processed (camera frames dropped
/// while the detector was busy are not counted), so it measures end-to-end
/// pipeline throughput on the device.
class PerfMonitor {
  PerfMonitor({this.alpha = 0.15});

  /// Smoothing factor for the exponential moving averages.
  final double alpha;

  double fps = 0;
  double inferenceMs = 0;
  double preprocessMs = 0;
  double postprocessMs = 0;
  int frames = 0;

  DateTime? _lastFrame;

  void record(DetectionResult r, DateTime now) {
    final last = _lastFrame;
    if (last != null) {
      final dt = now.difference(last).inMicroseconds / 1e6;
      if (dt > 0) fps = _ema(fps, 1 / dt);
    }
    _lastFrame = now;
    inferenceMs = _ema(inferenceMs, r.inferenceMs);
    preprocessMs = _ema(preprocessMs, r.preprocessMs);
    postprocessMs = _ema(postprocessMs, r.postprocessMs);
    frames++;
  }

  double _ema(double prev, double x) =>
      frames == 0 || prev == 0 ? x : prev + alpha * (x - prev);

  void reset() {
    fps = inferenceMs = preprocessMs = postprocessMs = 0;
    frames = 0;
    _lastFrame = null;
  }

  String get summary => 'fps=${fps.toStringAsFixed(1)} '
      'infer=${inferenceMs.toStringAsFixed(1)}ms '
      'pre=${preprocessMs.toStringAsFixed(1)}ms '
      'post=${postprocessMs.toStringAsFixed(1)}ms';
}
