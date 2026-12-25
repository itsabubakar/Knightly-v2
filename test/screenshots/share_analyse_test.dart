// Knightly: renders a shared puzzle analysed, then saved (the position sheet, New puzzle's Analyse,
// the solution hidden in the moves, the save sheet) at a phone's size, to compare with the design
// prototype. Not a test of behaviour: run it on its own, it writes PNGs to build/screenshots/.
//
//   flutter test test/screenshots/share_analyse_test.dart
//   python scripts/compare_screens.py
@Tags(['screenshots'])
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/service/shared_pgn_service.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../test_helpers.dart';
import 'screenshot_helpers.dart';

/// A Chess Tempo problem: Black's 1...Rd2 sets it up, White finds 1.Bc3, Rxe2 2.Bxa5.
const _problem = '''
[Event "CT Problem"]
[Site "Chesstempo.com"]
[SetUp "1"]
[FEN "2R5/6pk/4pn2/q6p/8/3rPPP1/1B2Q2P/5K2 b - - 0 0"]

1...Rd2 1.Bc3 Rxe2 2.Bxa5 *
''';

void _mockWakelock(WidgetTester tester) =>
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );

void main() {
  setUpAll(loadScreenshotFonts);
  final shared = sharedPosition(_problem)!;

  testWidgets('New puzzle › Analyse › Show › Save', (tester) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              NewPuzzleScreen.buildRoute(
                fen: shared.position.fen,
                source: shared.source,
                setup: shared.setup,
                answer: shared.answer,
                line: shared.line,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // Lets the engine's search (started on opening) run out.
    await tester.pump(const Duration(seconds: 10));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('new-puzzle-analyse')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await shoot(tester, '71-new-puzzle-analyse');

    await tester.tap(find.byKey(const ValueKey('new-puzzle-analyse')));
    await tester.pumpAndSettle();
    await shoot(tester, '72-analysis-solution-hidden');

    await tester.tap(find.byKey(const ValueKey('analysis-show-solution')));
    await tester.pumpAndSettle();
    // A line of the user's own: what if White takes the rook?
    await playMove(tester, 'e2', 'd2');
    await tester.pumpAndSettle();
    await shoot(tester, '73-analysis-solution-shown');

    await tester.tap(find.byKey(const ValueKey('analysis-save-puzzle')));
    await tester.pumpAndSettle();
    await shoot(tester, '74-save-from-board');

    await tester.tap(find.byKey(const ValueKey('puzzle-save-confirm')));
    await tester.pumpAndSettle();
    await shoot(tester, '75-puzzle-saved');
  });

  testWidgets('the position sheet, then Analyse', (tester) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showPositionSheet(
              context,
              shared.position,
              source: shared.source,
              setup: shared.setup,
              answer: shared.answer,
              line: shared.line,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await shoot(tester, '70-position-sheet');

    await tester.tap(find.byKey(const ValueKey('picture-analyse')));
    await tester.pumpAndSettle();
    await shoot(tester, '76-analysis-from-sheet');
  });
}
