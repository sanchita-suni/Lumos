import '../config.dart';
import '../detection/detection.dart';

enum Direction { left, ahead, right }

/// How urgently a class should be announced.
enum Priority {
  /// Moving vehicles and level changes: announce first.
  high(3),

  /// Things that move or need attention.
  medium(2),

  /// Static street furniture.
  low(1);

  const Priority(this.weight);
  final int weight;
}

const Map<String, Priority> classPriority = {
  'car': Priority.high,
  'bus': Priority.high,
  'truck': Priority.high,
  'motorcycle': Priority.high,
  'bicycle': Priority.high,
  'stairs': Priority.high,
  'door': Priority.high,
  'person': Priority.medium,
  'dog': Priority.medium,
  'traffic light': Priority.medium,
  'traffic sign': Priority.low,
  'street light': Priority.low,
  'bench': Priority.low,
  'chair': Priority.low,
  'table': Priority.low,
};

/// Something worth saying out loud.
class Announcement {
  const Announcement({
    required this.label,
    required this.direction,
    required this.isClose,
    required this.priority,
  });

  final String label;
  final Direction direction;
  final bool isClose;
  final Priority priority;

  /// The spoken phrase, e.g. "car ahead, left" or "stairs close, ahead".
  String get phrase {
    final where = switch (direction) {
      Direction.left => ', left',
      Direction.right => ', right',
      Direction.ahead => '',
    };
    if (isClose) {
      return '$label close${direction == Direction.ahead ? ', ahead' : where}';
    }
    return '$label ahead$where';
  }

  @override
  String toString() => 'Announcement($phrase)';
}

Direction directionOf(Detection d,
    {double sideBoundary = LumosConfig.sideBoundary}) {
  final x = d.centerX;
  if (x < sideBoundary) return Direction.left;
  if (x > 1 - sideBoundary) return Direction.right;
  return Direction.ahead;
}

bool isClose(Detection d) {
  final threshold = LumosConfig.closeHeightOverrides[d.label] ??
      LumosConfig.closeHeightFraction;
  return d.height >= threshold;
}

/// Decides which detection, if any, to announce for the current frame.
///
/// Stateful: it remembers how many consecutive frames each class has been
/// seen (to ignore one-frame flickers) and when each class was last spoken
/// (per-class cooldown). Pure Dart with an injectable clock, so it is unit
/// tested without TTS or a device.
class AlertPolicy {
  AlertPolicy({
    this.cooldown = LumosConfig.perClassCooldown,
    this.closeEscalationCooldown = LumosConfig.closeEscalationCooldown,
    this.framesToConfirm = LumosConfig.framesToConfirm,
  });

  final Duration cooldown;
  final Duration closeEscalationCooldown;
  final int framesToConfirm;

  final Map<String, int> _streak = {};
  final Map<String, DateTime> _lastSpoken = {};
  final Map<String, bool> _lastWasClose = {};

  /// Urgency score used to rank candidates: priority tier, then closeness,
  /// then being straight ahead, then apparent size.
  static double urgency(Detection d) {
    final p = classPriority[d.label] ?? Priority.low;
    return p.weight +
        (isClose(d) ? 2.5 : 0) +
        (directionOf(d) == Direction.ahead ? 0.5 : 0) +
        d.height;
  }

  /// Updates state with this frame's [detections] and returns the single most
  /// urgent announcement that is confirmed and not cooling down, or null.
  ///
  /// Pass [canSpeak] = false while speech is still playing: streaks keep
  /// updating but nothing is selected (or marked as spoken), so alerts never
  /// queue up and go stale.
  Announcement? update(List<Detection> detections, DateTime now,
      {bool canSpeak = true}) {
    // Keep only the most urgent box of each class.
    final best = <String, Detection>{};
    for (final d in detections) {
      final current = best[d.label];
      if (current == null || urgency(d) > urgency(current)) best[d.label] = d;
    }

    // Track consecutive-frame streaks.
    _streak.removeWhere((label, _) => !best.containsKey(label));
    for (final label in best.keys) {
      _streak[label] = (_streak[label] ?? 0) + 1;
    }

    if (!canSpeak) return null;

    final ranked = best.values.toList()
      ..sort((a, b) => urgency(b).compareTo(urgency(a)));

    for (final d in ranked) {
      if ((_streak[d.label] ?? 0) < framesToConfirm) continue;
      final close = isClose(d);
      final last = _lastSpoken[d.label];
      if (last != null) {
        final since = now.difference(last);
        final escalated = close && !(_lastWasClose[d.label] ?? false);
        final gap = escalated ? closeEscalationCooldown : cooldown;
        if (since < gap) continue;
      }
      _lastSpoken[d.label] = now;
      _lastWasClose[d.label] = close;
      return Announcement(
        label: d.label,
        direction: directionOf(d),
        isClose: close,
        priority: classPriority[d.label] ?? Priority.low,
      );
    }
    return null;
  }

  void reset() {
    _streak.clear();
    _lastSpoken.clear();
    _lastWasClose.clear();
  }
}
