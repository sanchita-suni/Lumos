import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumos/detection/detection.dart';
import 'package:lumos/detection/letterbox.dart';
import 'package:lumos/detection/tensor_codec.dart';
import 'package:lumos/detection/yolo_decoder.dart';

import 'fixtures/yolo_fixture.dart';

void main() {
  final letterbox = Letterbox.compute(
      fixtureFrameWidth, fixtureFrameHeight, fixtureInputSize);
  final shapeCF = [1, fixtureChannels, fixtureAnchorsCount];
  final shapeCL = [1, fixtureAnchorsCount, fixtureChannels];

  YoloDecoder decoder({bool normalized = true}) => YoloDecoder(
        labels: fixtureLabels,
        confidenceThreshold: 0.4,
        iouThreshold: 0.45,
        boxesNormalized: normalized,
      );

  group('Letterbox', () {
    test('portrait 480x640 into 320', () {
      expect(letterbox.scale, 0.5);
      expect(letterbox.contentWidth, 240);
      expect(letterbox.contentHeight, 320);
      expect(letterbox.padX, 40);
      expect(letterbox.padY, 0);
    });

    test('landscape 640x480 pads top and bottom', () {
      final lb = Letterbox.compute(640, 480, 320);
      expect(lb.padX, 0);
      expect(lb.padY, 40);
      expect(lb.toSourceY(40), 0);
      expect(lb.toSourceY(280), 1);
    });
  });

  group('YoloDecoder', () {
    test('applies threshold, per-class NMS and padding filter', () {
      final dets =
          decoder().decode(fixtureChannelsFirst(), shapeCF, letterbox);
      expect(dets.map((d) => d.label), ['person', 'car', 'car']);
      expect(dets.map((d) => d.score),
          [closeTo(0.90, 1e-6), closeTo(0.70, 1e-6), closeTo(0.60, 1e-6)]);
    });

    test('maps boxes back to normalised frame coordinates', () {
      final person =
          decoder().decode(fixtureChannelsFirst(), shapeCF, letterbox).first;
      // Input px: x 120..200, y 80..240 -> frame px: x 160..320, y 160..480.
      expect(person.left, closeTo(160 / 480, 1e-6));
      expect(person.right, closeTo(320 / 480, 1e-6));
      expect(person.top, closeTo(160 / 640, 1e-6));
      expect(person.bottom, closeTo(480 / 640, 1e-6));
      expect(person.centerX, closeTo(0.5, 1e-6));
      expect(person.height, closeTo(0.5, 1e-6));
    });

    test('channels-last layout gives identical results', () {
      final a = decoder().decode(fixtureChannelsFirst(), shapeCF, letterbox);
      final b = decoder().decode(fixtureChannelsLast(), shapeCL, letterbox);
      expect(b.length, a.length);
      for (var i = 0; i < a.length; i++) {
        expect(b[i].label, a[i].label);
        expect(b[i].left, closeTo(a[i].left, 1e-6));
        expect(b[i].bottom, closeTo(a[i].bottom, 1e-6));
      }
    });

    test('pixel-space boxes decode the same as normalised ones', () {
      final a = decoder().decode(fixtureChannelsFirst(), shapeCF, letterbox);
      final b = decoder(normalized: false).decode(
          fixtureChannelsFirst(coordScale: fixtureInputSize.toDouble()),
          shapeCF,
          letterbox);
      expect(b.map((d) => d.label), a.map((d) => d.label));
      expect(b.first.left, closeTo(a.first.left, 1e-5));
    });

    test('accepts a squeezed 2-D shape', () {
      final dets = decoder().decode(fixtureChannelsFirst(),
          [fixtureChannels, fixtureAnchorsCount], letterbox);
      expect(dets.length, 3);
    });

    test('rejects an output that does not match the label count', () {
      expect(
          () => decoder()
              .decode(fixtureChannelsFirst(), [1, 84, 6], letterbox),
          throwsArgumentError);
    });

    test('decodes a dequantised INT8 tensor within quantisation error', () {
      // Symmetric-ish int8 quantisation of the fixture, as the INT8 model
      // emits it: q = round(x / scale) + zp.
      const scale = 1 / 255;
      const zp = -128;
      final f = fixtureChannelsFirst();
      final q = Int8List(f.length);
      for (var i = 0; i < f.length; i++) {
        q[i] = ((f[i] / scale).round() + zp).clamp(-128, 127);
      }
      final codec = TensorCodec(
        inputKind: TensorKind.float32,
        outputKind: TensorKind.int8,
        outputScale: scale,
        outputZeroPoint: zp,
      );
      final deq = codec.decodeOutput(q.buffer.asUint8List());
      final dets = decoder().decode(deq, shapeCF, letterbox);
      expect(dets.map((d) => d.label), ['person', 'car', 'car']);
      expect(dets.first.left, closeTo(160 / 480, 0.01));
    });
  });

  group('nonMaxSuppression', () {
    Detection box(int cls, double score, double l, double t, double r,
            double b) =>
        Detection(
            classId: cls,
            label: '$cls',
            score: score,
            left: l,
            top: t,
            right: r,
            bottom: b);

    test('iou of identical, disjoint and half-overlapping boxes', () {
      final a = box(0, 1, 0, 0, 1, 1);
      expect(iou(a, a), closeTo(1, 1e-9));
      expect(iou(a, box(0, 1, 2, 2, 3, 3)), 0);
      // Overlap 0.5, union 1.5.
      expect(iou(a, box(0, 1, 0.5, 0, 1.5, 1)), closeTo(1 / 3, 1e-9));
    });

    test('suppresses same class but keeps other classes', () {
      final kept = nonMaxSuppression([
        box(0, 0.6, 0, 0, 1, 1),
        box(0, 0.9, 0.05, 0, 1.05, 1),
        box(1, 0.5, 0, 0, 1, 1),
      ], iouThreshold: 0.5);
      expect(kept.map((d) => (d.classId, d.score)), [(0, 0.9), (1, 0.5)]);
    });

    test('keeps same-class boxes below the IoU threshold', () {
      final kept = nonMaxSuppression([
        box(0, 0.9, 0, 0, 1, 1),
        box(0, 0.8, 0.5, 0, 1.5, 1), // IoU 1/3
      ], iouThreshold: 0.45);
      expect(kept.length, 2);
    });

    test('equal scores: the earlier anchor wins, deterministically', () {
      final first = box(0, 0.5, 0, 0, 1, 1);
      final second = box(0, 0.5, 0.05, 0, 1.05, 1);
      for (var run = 0; run < 5; run++) {
        final kept =
            nonMaxSuppression([first, second], iouThreshold: 0.45);
        expect(kept, [same(first)]);
      }
    });

    test('truncates to maxDetections, highest scores first', () {
      final many = [
        for (var i = 0; i < 10; i++)
          box(0, i / 10, i * 2.0, 0, i * 2.0 + 1, 1),
      ];
      final kept =
          nonMaxSuppression(many, iouThreshold: 0.5, maxDetections: 3);
      expect(kept.map((d) => d.score), [0.9, 0.8, 0.7]);
    });
  });
}
