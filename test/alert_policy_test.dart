import 'package:flutter_test/flutter_test.dart';
import 'package:lumos/alerts/alert_policy.dart';
import 'package:lumos/detection/detection.dart';

Detection det(String label,
        {double cx = 0.5, double h = 0.2, double w = 0.1, double score = 0.8}) =>
    Detection(
      classId: 0,
      label: label,
      score: score,
      left: cx - w / 2,
      top: 0.5 - h / 2,
      right: cx + w / 2,
      bottom: 0.5 + h / 2,
    );

void main() {
  final t0 = DateTime(2026, 1, 1, 12);
  Duration s(double secs) => Duration(milliseconds: (secs * 1000).round());

  group('direction and closeness', () {
    test('left / ahead / right from box centre', () {
      expect(directionOf(det('car', cx: 0.1)), Direction.left);
      expect(directionOf(det('car', cx: 0.5)), Direction.ahead);
      expect(directionOf(det('car', cx: 0.9)), Direction.right);
    });

    test('close when the box is tall, with per-class overrides', () {
      expect(isClose(det('person', h: 0.6)), isTrue);
      expect(isClose(det('person', h: 0.3)), isFalse);
      // Doors are tall even when far away.
      expect(isClose(det('door', h: 0.6)), isFalse);
      expect(isClose(det('door', h: 0.8)), isTrue);
    });

    test('phrases', () {
      Announcement a(Direction d, bool close) => Announcement(
          label: 'car', direction: d, isClose: close, priority: Priority.high);
      expect(a(Direction.left, false).phrase, 'car ahead, left');
      expect(a(Direction.ahead, false).phrase, 'car ahead');
      expect(a(Direction.right, false).phrase, 'car ahead, right');
      expect(a(Direction.left, true).phrase, 'car close, left');
      expect(a(Direction.ahead, true).phrase, 'car close, ahead');
    });
  });

  group('AlertPolicy', () {
    test('needs consecutive frames before announcing', () {
      final p = AlertPolicy(framesToConfirm: 2);
      expect(p.update([det('car')], t0), isNull);
      expect(p.update([det('car')], t0.add(s(0.1)))?.label, 'car');
    });

    test('a gap in detections resets the streak', () {
      final p = AlertPolicy(framesToConfirm: 2);
      p.update([det('car')], t0);
      p.update([], t0.add(s(0.1)));
      expect(p.update([det('car')], t0.add(s(0.2))), isNull);
    });

    test('per-class cooldown suppresses repeats', () {
      final p = AlertPolicy(framesToConfirm: 1, cooldown: s(5));
      expect(p.update([det('car')], t0), isNotNull);
      expect(p.update([det('car')], t0.add(s(2))), isNull);
      expect(p.update([det('car')], t0.add(s(5.1))), isNotNull);
    });

    test('cooldown is per class', () {
      final p = AlertPolicy(framesToConfirm: 1, cooldown: s(5));
      expect(p.update([det('car')], t0)?.label, 'car');
      expect(p.update([det('car'), det('dog')], t0.add(s(1)))?.label, 'dog');
    });

    test('becoming close re-announces after the short escalation gap', () {
      final p = AlertPolicy(
          framesToConfirm: 1,
          cooldown: s(5),
          closeEscalationCooldown: s(1.5));
      expect(p.update([det('car', h: 0.2)], t0)?.isClose, isFalse);
      expect(p.update([det('car', h: 0.6)], t0.add(s(1))), isNull);
      final a = p.update([det('car', h: 0.6)], t0.add(s(2)));
      expect(a?.isClose, isTrue);
      // Still close: normal cooldown applies again.
      expect(p.update([det('car', h: 0.6)], t0.add(s(4))), isNull);
    });

    test('vehicles, stairs and doors outrank street furniture', () {
      final p = AlertPolicy(framesToConfirm: 1);
      final a = p.update([
        det('bench', cx: 0.5, h: 0.3),
        det('stairs', cx: 0.2, h: 0.2),
      ], t0);
      expect(a?.label, 'stairs');
      expect(a?.direction, Direction.left);
    });

    test('a close obstacle outranks a distant high-priority one', () {
      final p = AlertPolicy(framesToConfirm: 1);
      final a = p.update([
        det('car', cx: 0.9, h: 0.1),
        det('chair', cx: 0.5, h: 0.7),
      ], t0);
      expect(a?.label, 'chair');
      expect(a?.isClose, isTrue);
    });

    test('nothing is selected or consumed while speech is playing', () {
      final p = AlertPolicy(framesToConfirm: 2);
      expect(p.update([det('car')], t0, canSpeak: false), isNull);
      expect(p.update([det('car')], t0.add(s(0.1)), canSpeak: false), isNull);
      // Streak kept counting, and the car was not marked as spoken.
      expect(p.update([det('car')], t0.add(s(0.2)))?.label, 'car');
    });
  });
}
