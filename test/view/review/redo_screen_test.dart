import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/review/redo_screen.dart';
import 'package:lichess_mobile/src/widgets/game_layout.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// The engine's look at a wrong move, without the engine: White mates with Qxf7#.
class _FakeMistakePuzzleService(super.ref) extends MistakePuzzleService {
  @override
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async =>
      (eval: (cp: null, mate: 1), reply: 'h5f7');
}

/// Lets the database work (real time) while the widgets are pumped.
Future<void> _settleDb(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('a wrong move: its evaluation and the answer to it, no correction, then try again', (
    tester,
  ) async {
    // 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7#: Black's mistake was Nf6, g6 was best.
    final results = <RedoResult>[];
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      overrides: {
        mistakePuzzleServiceProvider: mistakePuzzleServiceProvider.overrideWith(
          _FakeMistakePuzzleService.new,
        ),
      },
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            RedoScreen.buildRoute(
              cardIds: const IListConst(['mistake:abcdefgh:5']),
              games: const IListConst([]),
              step: 4,
              stepLabel: '4 of 6 · Redo',
              onAnswered: results.add,
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    const path = ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4'];
    await tester.runAsync(() async {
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
        title: 'vs opponent, move 3',
        played: 'g8f6',
        beforeEval: (cp: 30, mate: null),
        playedEval: (cp: null, mate: 1),
        bestEval: (cp: 40, mate: null),
      );
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _settleDb(tester);

    expect(find.text('4 of 6 · Redo · 1 of 1'), findsOneWidget);
    expect(find.text('Black to play · find the best move'), findsOneWidget);
    // Nothing gives the answer away: not the game's move, nor an evaluation.
    expect(find.text('Your tag and note are hidden until you answer'), findsOneWidget);
    expect(find.textContaining('Nf6'), findsNothing);

    // The game's move again: wrong, and not corrected.
    await playMove(tester, 'g8', 'f6', orientation: Side.black);
    await tester.pump();
    expect(find.text('Not this one'), findsOneWidget);
    expect(find.text('You played Nf6 again · try another move'), findsOneWidget);
    expect(tester.widget<GameLayout>(find.byType(GameLayout)).shapes, isNull);
    expect(results.single, (cardId: 'mistake:abcdefgh:5', right: false, sameMove: true));

    // Its evaluation, then the opponent's answer on the board.
    await tester.pump(const Duration(milliseconds: 700));
    expect(
      find.textContaining('Nf6 · #−1 · they answer Qxf7#', findRichText: true),
      findsOneWidget,
    );
    expect(boardHasPiece(tester, Square.f7, Piece.whiteQueen), isTrue);

    // Again: the position as it was.
    await tester.tap(find.byKey(const ValueKey('redo-try-again')));
    await tester.pump();
    expect(find.text('Black to play · find the best move'), findsOneWidget);
    expect(boardHasPiece(tester, Square.h5, Piece.whiteQueen), isTrue);

    // Found the second time: still counted as missed.
    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Found it, the second time'), findsOneWidget);
    expect(find.textContaining('g6 · the best move', findRichText: true), findsOneWidget);
    expect(results, hasLength(1));
  });

  testWidgets("Show the answer: the best move as an arrow, and the game's move", (tester) async {
    final results = <RedoResult>[];
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            RedoScreen.buildRoute(
              cardIds: const IListConst(['mistake:abcdefgh:0']),
              games: const IListConst([]),
              step: 4,
              stepLabel: '4 of 6 · Redo',
              onAnswered: results.add,
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      await saveTrainingCard(
        db,
        userId: fakeAuthUser.user.id,
        id: 'mistake:abcdefgh:0',
        kind: TrainingKind.mistake,
        sourceId: 'abcdefgh',
        fen: Chess.initial.fen,
        answer: 'e2e4',
        path: const [],
        orientation: Side.white,
        title: 'vs opponent, move 1',
        played: 'g2g4',
        beforeEval: (cp: 20, mate: null),
        playedEval: (cp: -90, mate: null),
      );
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _settleDb(tester);

    await tester.tap(find.byKey(const ValueKey('redo-show-answer')));
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Not this time'), findsOneWidget);
    expect(find.text('You played g4 in the game'), findsOneWidget);
    expect(find.text('+0.2 → −0.9'), findsOneWidget);
    final arrow = tester
        .widget<GameLayout>(find.byType(GameLayout))
        .shapes
        ?.whereType<Arrow>()
        .single;
    expect(arrow?.dest, Square.e4);
    expect(results.single.right, isFalse);
  });
}
