import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:vibration/vibration.dart';

import '../alerts/alert_policy.dart';
import '../config.dart';
import '../detection/detection.dart';

/// Turns detections into spoken alerts and haptic feedback.
class AlertService {
  AlertService({AlertPolicy? policy}) : policy = policy ?? AlertPolicy();

  final AlertPolicy policy;
  final FlutterTts _tts = FlutterTts();
  bool _speakingFlag = false;
  DateTime _speakingSince = DateTime.fromMillisecondsSinceEpoch(0);

  /// Some TTS engines occasionally never fire the completion callback; treat
  /// an utterance as finished after this long so alerts cannot stall.
  static const _maxUtterance = Duration(seconds: 6);

  bool get _speaking =>
      _speakingFlag &&
      DateTime.now().difference(_speakingSince) < _maxUtterance;

  set _speaking(bool value) {
    if (value) _speakingSince = DateTime.now();
    _speakingFlag = value;
  }
  bool _canVibrate = false;
  DateTime _lastVibration = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> init() async {
    await _tts.setLanguage(LumosConfig.ttsLanguage);
    await _tts.setSpeechRate(LumosConfig.ttsSpeechRate);
    await _tts.setPitch(1.0);
    await _tts.awaitSpeakCompletion(false);
    _tts.setStartHandler(() => _speaking = true);
    _tts.setCompletionHandler(() => _speaking = false);
    _tts.setCancelHandler(() => _speaking = false);
    _tts.setErrorHandler((_) => _speaking = false);
    _canVibrate = await Vibration.hasVibrator();
  }

  /// Feeds one frame of detections through the policy and speaks the result.
  Future<Announcement?> onDetections(List<Detection> detections) async {
    final now = DateTime.now();
    final announcement =
        policy.update(detections, now, canSpeak: !_speaking);
    if (announcement == null) return null;

    if (announcement.isClose) _vibrate(now);
    _speaking = true; // set before the engine's start callback arrives
    await _tts.speak(announcement.phrase);
    if (kDebugMode) debugPrint('Lumos alert: ${announcement.phrase}');
    return announcement;
  }

  /// Speaks a status message (e.g. "navigation started"), interrupting
  /// anything in progress.
  Future<void> say(String text) async {
    await _tts.stop();
    _speaking = true;
    await _tts.speak(text);
  }

  void _vibrate(DateTime now) {
    if (!_canVibrate) return;
    if (now.difference(_lastVibration) < LumosConfig.vibrationCooldown) return;
    _lastVibration = now;
    Vibration.vibrate(duration: LumosConfig.vibrationMs);
  }

  Future<void> stop() async {
    policy.reset();
    await _tts.stop();
    _speaking = false;
  }
}
