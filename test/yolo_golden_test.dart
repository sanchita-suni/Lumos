import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumos/detection/detection.dart';
import 'package:lumos/detection/letterbox.dart';
import 'package:lumos/detection/tensor_codec.dart';
import 'package:lumos/detection/yolo_decoder.dart';

/// Checks the Dart decoder against Ultralytics' own post-processing on a raw
/// output tensor captured from the shipped INT8 model
/// (see scripts/make_decoder_fixture.py).
void main() {
  final metaFile = File('test/fixtures/yolo_golden.json');
  final binFile = File('test/fixtures/yolo_golden_output.bin');
  final skip = !metaFile.existsSync() || !binFile.existsSync()
      ? 'golden fixture not generated'
      : null;

  test('decoder matches Ultralytics NMS on real model output', () {
    final meta = jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
    final raw = binFile.readAsBytesSync();
    final kind = switch (meta['output_dtype']) {
      'int8' => TensorKind.int8,
      'uint8' => TensorKind.uint8,
      _ => TensorKind.float32,
    };
    final codec = TensorCodec(
      inputKind: TensorKind.float32,
      outputKind: kind,
      outputScale: (meta['output_scale'] as num).toDouble(),
      outputZeroPoint: meta['output_zero_point'] as int,
    );
    final output = codec.decodeOutput(Uint8List.fromList(raw));
    final decoder = YoloDecoder(
      labels: List<String>.from(meta['labels'] as List),
      confidenceThreshold: (meta['conf'] as num).toDouble(),
      iouThreshold: (meta['iou'] as num).toDouble(),
      maxDetections: meta['max_det'] as int,
    );
    final lb = Letterbox.compute(meta['frame_width'] as int,
        meta['frame_height'] as int, meta['input_size'] as int);
    final dets = decoder.decode(
        output, List<int>.from(meta['output_shape'] as List), lb);

    final expected = (meta['expected'] as List).cast<Map<String, dynamic>>();
    expect(expected, isNotEmpty);
    expect(dets.length, expected.length);

    // INT8 outputs contain many exactly-equal scores. When two overlapping
    // same-class anchors tie, NMS keeps whichever it visits first, and torch
    // and Dart may visit them in a different order. So match as a set: every
    // Ultralytics detection needs a Dart detection with the same label and
    // score whose box overlaps it almost entirely (IoU >= 0.75).
    final unmatched = [...dets];
    for (final e in expected) {
      final ref = Detection(
        classId: -1,
        label: e['label'] as String,
        score: (e['score'] as num).toDouble(),
        left: (e['left'] as num).toDouble(),
        top: (e['top'] as num).toDouble(),
        right: (e['right'] as num).toDouble(),
        bottom: (e['bottom'] as num).toDouble(),
      );
      final i = unmatched.indexWhere((d) =>
          d.label == ref.label &&
          (d.score - ref.score).abs() < 1e-4 &&
          iou(d, ref) >= 0.75);
      expect(i, isNot(-1), reason: 'no Dart detection matches $ref\nDart: $dets');
      unmatched.removeAt(i);
    }
    expect(unmatched, isEmpty);
    // Still sorted by descending score.
    for (var i = 1; i < dets.length; i++) {
      expect(dets[i].score, lessThanOrEqualTo(dets[i - 1].score));
    }
  }, skip: skip);
}
