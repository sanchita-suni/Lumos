import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lumos/widgets/start_stop_button.dart';

void main() {
  Widget host({required bool running, required VoidCallback onPressed}) =>
      MaterialApp(
        home: Scaffold(
          body: StartStopButton(
              running: running, enabled: true, onPressed: onPressed),
        ),
      );

  testWidgets('exposes a TalkBack label that reflects state', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(running: false, onPressed: () {}));
    expect(find.bySemanticsLabel('Start navigation'), findsOneWidget);

    await tester.pumpWidget(host(running: true, onPressed: () {}));
    expect(find.bySemanticsLabel('Stop navigation'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('tap invokes the callback', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(running: false, onPressed: () => taps++));
    await tester.tap(find.byType(StartStopButton));
    expect(taps, 1);
  });

  testWidgets('meets Android tap-target and contrast guidelines',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host(running: false, onPressed: () {}));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });
}
