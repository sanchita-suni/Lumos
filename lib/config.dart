/// Tunable constants for the detection and alert pipeline.
///
/// Thresholds were chosen on the validation split only; the test split is
/// reserved for the final reported numbers.
abstract final class LumosConfig {
  static const modelAsset = 'assets/model.tflite';
  static const labelsAsset = 'assets/labelmap.txt';

  // --- Detector ---
  static const interpreterThreads = 4;
  static const confidenceThreshold = 0.40;
  static const iouThreshold = 0.45;
  static const maxDetections = 30;

  // --- Alerts ---
  /// Speech language for flutter_tts.
  static const ttsLanguage = 'en-IN';
  static const ttsSpeechRate = 0.55;

  /// Box centre x below this is "left", above `1 - this` is "right".
  static const sideBoundary = 0.35;

  /// A box taller than this fraction of the frame is "close".
  static const closeHeightFraction = 0.45;

  /// Classes that are tall even when far away need a higher bar for "close".
  static const closeHeightOverrides = <String, double>{
    'door': 0.75,
    'stairs': 0.65,
    'street light': 0.85,
    'traffic light': 0.6,
    'traffic sign': 0.6,
  };

  /// Minimum time between two announcements of the same class.
  static const perClassCooldown = Duration(seconds: 5);

  /// A class that becomes close may be re-announced after this shorter gap.
  static const closeEscalationCooldown = Duration(milliseconds: 1500);

  /// An object must be seen in this many consecutive processed frames before
  /// it is announced, which filters single-frame false positives.
  static const framesToConfirm = 2;

  /// Vibration length for close obstacles, and the minimum gap between
  /// vibrations.
  static const vibrationMs = 150;
  static const vibrationCooldown = Duration(seconds: 1);

  /// How often the FPS / latency log line is printed.
  static const perfLogInterval = Duration(seconds: 2);
}
