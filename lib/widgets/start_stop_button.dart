import 'package:flutter/material.dart';

/// One large, high-contrast control that starts and stops navigation.
///
/// It fills the bottom of the screen so it is easy to find by touch, and
/// exposes a clear label, state and hint to TalkBack / VoiceOver.
class StartStopButton extends StatelessWidget {
  const StartStopButton({
    super.key,
    required this.running,
    required this.enabled,
    required this.onPressed,
  });

  final bool running;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = running ? 'Stop navigation' : 'Start navigation';
    final background = running ? const Color(0xFFFFD600) : Colors.white;

    return Semantics(
      button: true,
      enabled: enabled,
      toggled: running,
      label: label,
      hint: running
          ? 'Double tap to stop obstacle alerts'
          : 'Double tap to start spoken obstacle alerts',
      excludeSemantics: true,
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: enabled ? onPressed : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: background,
            foregroundColor: Colors.black,
            disabledBackgroundColor: Colors.grey.shade800,
            disabledForegroundColor: Colors.white70,
            padding: const EdgeInsets.symmetric(vertical: 36),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(24)),
              side: BorderSide(color: Colors.black, width: 4),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(running ? Icons.stop_circle : Icons.play_circle_fill,
                  size: 56),
              const SizedBox(width: 16),
              Flexible(
                child: Text(
                  running ? 'STOP' : 'START',
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
