import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../config.dart';
import '../detection/detection.dart';
import '../detection/preprocess.dart';
import '../services/alert_service.dart';
import '../services/camera_service.dart';
import '../services/detector_service.dart';
import '../services/perf_monitor.dart';
import '../widgets/debug_overlay.dart';
import '../widgets/start_stop_button.dart';

class NavigationScreen extends StatefulWidget {
  const NavigationScreen({super.key});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen>
    with WidgetsBindingObserver {
  final _camera = CameraService();
  final _detector = DetectorService();
  final _alerts = AlertService();
  final _perf = PerfMonitor();

  bool _ready = false;
  bool _running = false;
  bool _showDebug = false;
  String _status = 'Loading…';
  List<Detection> _detections = const [];
  DateTime _lastPerfLog = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    try {
      await _alerts.init();
      final info = await _detector.start();
      debugPrint('Lumos model: $info, ${_detector.labels.length} classes');
      await _camera.init();
      if (!mounted) return;
      setState(() {
        _ready = true;
        _status = 'Ready. Tap start to begin.';
      });
      await _alerts.say('Lumos ready. Tap the bottom of the screen to start.');
    } on CameraException catch (e) {
      _fail(e.code.contains('Access')
          ? 'Camera permission is needed. Enable it in Settings.'
          : 'Camera error: ${e.description ?? e.code}');
    } catch (e) {
      _fail('Could not start: $e');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() => _status = message);
    _alerts.say(message);
  }

  Future<void> _toggle() async {
    if (_running) {
      await _stop();
      await _alerts.say('Navigation stopped');
    } else {
      await _start();
    }
  }

  Future<void> _start() async {
    if (!_ready || _running || !_camera.isInitialized) return;
    _perf.reset();
    await _alerts.say('Navigation started');
    await WakelockPlus.enable();
    await _camera.start(_onFrame);
    if (!mounted) return;
    setState(() {
      _running = true;
      _status = 'Navigating';
    });
  }

  Future<void> _stop() async {
    if (!_running) return;
    await _camera.stop();
    await _alerts.stop();
    await WakelockPlus.disable();
    if (!mounted) return;
    setState(() {
      _running = false;
      _detections = const [];
      _status = 'Stopped. Tap start to begin.';
    });
  }

  Future<void> _onFrame(CameraFrame frame) async {
    final result = await _detector.detect(frame);
    if (!_running || !mounted) return;

    final now = DateTime.now();
    _perf.record(result, now);
    if (now.difference(_lastPerfLog) >= LumosConfig.perfLogInterval) {
      _lastPerfLog = now;
      debugPrint('Lumos perf: ${_perf.summary} '
          'dropped=${_camera.droppedFrames} objects=${result.detections.length}');
    }

    final announcement = await _alerts.onDetections(result.detections);
    if (!mounted) return;
    if (_showDebug || announcement != null) {
      setState(() {
        _detections = result.detections;
        if (announcement != null) _status = announcement.phrase;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The camera permission dialog also makes the app "inactive" while
    // initialize() is pending; only release a camera that is fully up.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_camera.isInitialized) _releaseCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (_ready && _camera.controller == null) _reacquireCamera();
    }
  }

  Future<void> _releaseCamera() async {
    await _stop();
    await _camera.dispose();
    if (mounted) setState(() {});
  }

  Future<void> _reacquireCamera() async {
    try {
      await _camera.init();
      if (mounted) setState(() {});
    } on CameraException catch (e) {
      _fail('Camera error: ${e.description ?? e.code}');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _camera.dispose();
    _detector.dispose();
    _alerts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Lumos',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            iconSize: 32,
            tooltip: _showDebug
                ? 'Hide performance overlay'
                : 'Show performance overlay',
            icon: Icon(_showDebug ? Icons.speed : Icons.speed_outlined,
                color: _showDebug ? Colors.greenAccent : Colors.white),
            onPressed: () => setState(() => _showDebug = !_showDebug),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: Center(child: _buildPreview())),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: StartStopButton(
                running: _running,
                enabled: _ready,
                onPressed: _toggle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview() {
    final controller = _camera.controller;
    if (!_ready || controller == null || !controller.value.isInitialized) {
      return Semantics(
        label: 'Loading camera',
        child: const CircularProgressIndicator(color: Colors.white),
      );
    }
    return AspectRatio(
      // Preview is portrait; the controller reports a landscape ratio.
      aspectRatio: 1 / controller.value.aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(child: CameraPreview(controller)),
          if (_showDebug)
            DebugOverlay(
              detections: _detections,
              perf: _perf,
              droppedFrames: _camera.droppedFrames,
              modelDescription: _detector.modelInfo?.toString() ?? '',
            ),
        ],
      ),
    );
  }
}
