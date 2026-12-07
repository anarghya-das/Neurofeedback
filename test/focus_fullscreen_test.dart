import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mw75_neuro/mw75_neuro.dart';

FocusWindow _window(List<double> means, math.Random random) => FocusWindow(
  start: 0,
  end: 2,
  features: Float64List.fromList([for (final m in means) m + 0.25 * (random.nextDouble() - 0.5) * 3]),
  muscle: 0.5,
  broadband: 1,
  lostFraction: 0,
);

FocusSession _scoredSession() {
  final random = math.Random(3);
  final rest = List.filled(36, 1.0);
  final focused = [for (var i = 0; i < 36; i++) i % 3 == 1 && i ~/ 3 >= 6 ? 0.5 : (i % 3 == 0 ? 1.2 : 1.0)];
  return FocusSession(headset: Mw75Headset(), publishToLsl: false)
    ..model = FocusModel.train(
      focusBlocks: [
        for (var b = 0; b < 4; b++) [for (var w = 0; w < 40; w++) _window(focused, random)],
      ],
      restBlocks: [
        for (var b = 0; b < 4; b++) [for (var w = 0; w < 40; w++) _window(rest, random)],
      ],
      now: DateTime(2026, 12, 7),
    )
    ..score = 72
    ..target = 58
    ..scoredSeconds = 280
    ..secondsAboveTarget = 190;
}

Future<void> _show(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(1200, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(1200, 800), disableAnimations: true),
        child: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  // Elizabeth's request after the South Campus test: in the participant's
  // full screen, people watched the number instead of the spaceship.
  for (final visual in FocusVisual.values) {
    testWidgets('the full screen shows the ${visual.label.toLowerCase()} alone, with no number or text', (
      tester,
    ) async {
      final session = _scoredSession();
      addTearDown(session.dispose);
      await _show(tester, FocusScoreView(session: session, visual: visual, fullScreen: true));

      expect(find.byType(FocusVisualView), findsOneWidget);
      expect(find.text('72'), findsNothing);
      expect(find.text('/ 100'), findsNothing);
      expect(find.textContaining('target'), findsNothing);
      expect(find.textContaining('Altitude'), findsNothing);
      expect(find.byType(Text), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the focus tab still shows the number beside the picture', (tester) async {
    final session = _scoredSession();
    addTearDown(session.dispose);
    await _show(tester, FocusScoreView(session: session, visual: FocusVisual.rocket));

    expect(find.text('72'), findsOneWidget);
    expect(find.textContaining('Altitude'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a noisy signal only dims the full-screen picture, with no message over it', (tester) async {
    final session = _scoredSession()..noisy = true;
    addTearDown(session.dispose);
    await _show(tester, FocusScoreView(session: session, fullScreen: true));

    expect(find.byType(FocusVisualView), findsOneWidget);
    expect(find.textContaining('noisy'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
