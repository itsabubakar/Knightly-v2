// Knightly: renders the one review flow (a wrong move answered, a miss back at the end in yellow,
// the analysis board from a review, the summary) at a phone's size, to compare with the design
// prototype. Not a test of behaviour: run it on its own, it writes PNGs to build/screenshots/.
//
//   flutter test test/screenshots/review_flow_test.dart
//   python scripts/compare_screens.py
@Tags(['screenshots'])
library;

import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../model/auth/fake_auth_storage.dart';
import '../test_helpers.dart';
import 'screenshot_helpers.dart';

/// The engine's look at a wrong move, without the engine: White mates with Qxf7#. The cases'
/// puzzles are never ready, to show the wait.
class _FakeMistakePuzzleService(super.ref) extends MistakePuzzleService {
  @override
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async =>
      (eval: (cp: null, mate: 1), reply: 'h5f7');

  @override
  Future<List<String>> cardsForMoves(
    List<({GameId gameId, int ply})> moves, {
    void Function(String id)? onReady,
  }) => Completer<List<String>>().future;
}

/// 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7#: Black's mistake was Nf6, g6 was best. And a puzzle
/// imported from Chess Tempo.
Future<void> _saveCards(ProviderContainer container) async {
  const path = ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4'];
  final db = await container.read(knightlyDatabaseProvider.future);
  Position position = Chess.initial;
  for (final uci in path) {
    position = position.play(Move.parse(uci)!);
  }
  await saveTrainingCard(
    db,
    userId: fakeAuthUser.user.id,
    id: 'mistake:abcdefgh:5',
    kind: TrainingKind.mistake,
    sourceId: 'abcdefgh',
    fen: position.fen,
    answer: 'g7g6',
    path: path,
    orientation: Side.black,
    title: 'vs Tomas_R, move 3',
    played: 'g8f6',
    beforeEval: (cp: 30, mate: null),
    playedEval: (cp: null, mate: 1),
    bestEval: (cp: 40, mate: null),
  );
  await saveTrainingCard(
    db,
    userId: fakeAuthUser.user.id,
    id: 'imported:ct',
    kind: TrainingKind.imported,
    sourceId: 'chesstempo',
    fen: '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1',
    answer: 'a1a8',
    path: const [],
    orientation: Side.white,
    title: 'Chess Tempo · 21 Dec',
  );
}

void _mockWakelock(WidgetTester tester) =>
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );

void main() {
  setUpAll(loadScreenshotFonts);

  final fakeService = mistakePuzzleServiceProvider.overrideWith(_FakeMistakePuzzleService.new);

  Future<void> open(WidgetTester tester, Route<void> Function() route) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(route()),
            child: const Text('Open'),
          ),
        ),
        overrides: {mistakePuzzleServiceProvider: fakeService},
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() => _saveCards(container));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('a review: a wrong move, a miss back at the end, the summary', (tester) async {
    await open(
      tester,
      () => TrainingSessionScreen.buildRoute(
        cardIds: const IListConst(['mistake:abcdefgh:5', 'imported:ct']),
      ),
    );
    await shoot(tester, '60-review-find');

    await playMove(tester, 'g8', 'f6', orientation: Side.black);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await shoot(tester, '61-review-wrong');

    await tester.tap(find.byKey(const ValueKey('training-show-solution')));
    await tester.pump();
    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await shoot(tester, '62-review-after-miss');

    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await settleScreenshot(tester);
    await playMove(tester, 'a1', 'a8');
    await tester.pump();
    await shoot(tester, '63-review-solved');

    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await shoot(tester, '64-review-retry');

    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await shoot(tester, '65-review-solved-retry');

    await tester.tap(find.byKey(const ValueKey('training-analyse')));
    await tester.pumpAndSettle();
    await shoot(tester, '66-analysis-from-retry');
    await tester.tap(find.byKey(const ValueKey('analysis-back-to-review')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await shoot(tester, '67-review-done');
  });

  testWidgets("a pattern's cases: no waiting", (tester) async {
    await open(
      tester,
      () => TrainingSessionScreen.buildRoute(
        title: 'Missed tactic',
        label: 'Missed tactic',
        moves: IList([for (var i = 0; i < 11; i++) (gameId: GameId('game00${10 + i}'), ply: 15)]),
      ),
    );
    await shoot(tester, '68-review-cases-preparing');
  });

  testWidgets('the weekly review', (tester) async {
    await open(
      tester,
      () => TrainingSessionScreen.buildRoute(
        cardIds: const IListConst(['mistake:abcdefgh:5']),
        title: 'Weekly review',
        label: 'Weekly review · 4 of 6',
      ),
    );
    await shoot(tester, '69-review-weekly');
  });
}
