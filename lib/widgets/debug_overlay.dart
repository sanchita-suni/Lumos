import 'package:flutter/material.dart';

import '../detection/detection.dart';
import '../services/perf_monitor.dart';

/// Draws detection boxes and an FPS / latency readout over the preview.
///
/// Hidden from TalkBack: it is a developer tool, and the boxes are already
/// conveyed by speech.
class DebugOverlay extends StatelessWidget {
  const DebugOverlay({
    super.key,
    required this.detections,
    required this.perf,
    required this.droppedFrames,
    required this.modelDescription,
  });

  final List<Detection> detections;
  final PerfMonitor perf;
  final int droppedFrames;
  final String modelDescription;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _BoxPainter(detections)),
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              color: Colors.black.withValues(alpha: 0.7),
              child: DefaultTextStyle(
                style: const TextStyle(
                  color: Colors.greenAccent,
                  fontSize: 13,
                  fontFamily: 'monospace',
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('FPS      ${perf.fps.toStringAsFixed(1)}'),
                    Text('infer    ${perf.inferenceMs.toStringAsFixed(1)} ms'),
                    Text('pre/post ${perf.preprocessMs.toStringAsFixed(1)} / '
                        '${perf.postprocessMs.toStringAsFixed(1)} ms'),
                    Text('dropped  $droppedFrames'),
                    Text('objects  ${detections.length}'),
                    Text(modelDescription,
                        style: const TextStyle(fontSize: 10)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BoxPainter extends CustomPainter {
  _BoxPainter(this.detections);

  final List<Detection> detections;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = Colors.yellowAccent;
    for (final d in detections) {
      final rect = Rect.fromLTRB(d.left * size.width, d.top * size.height,
          d.right * size.width, d.bottom * size.height);
      canvas.drawRect(rect, stroke);
      final tp = TextPainter(
        text: TextSpan(
          text: ' ${d.label} ${(d.score * 100).round()}% ',
          style: const TextStyle(
            color: Colors.black,
            backgroundColor: Colors.yellowAccent,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.left, (rect.top - tp.height).clamp(0, size.height)));
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) => old.detections != detections;
}
