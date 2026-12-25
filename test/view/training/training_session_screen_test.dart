import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/game_layout.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// The engine's look at a wrong move, without the engine: nothing to say.
class _NoEngineMistakePuzzleService(super.ref) extends MistakePuzzleService {
  @override
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async => null;
}

/// The engine's look at a wrong move, without the engine: White mates with Qxf7#.
class _MateMistakePuzzleService(super.ref) extends MistakePuzzleService {
  @override
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async =>
      (eval: (cp: null, mate: 1), reply: 'h5f7');
}

final _noEngine = {
  mistakePuzzleServiceProvider: mistakePuzzleServiceProvider.overrideWith(
    _NoEngineMistakePuzzleService.new,
  ),
};

/// Lets the database work (real time) while the widgets are pumped.
Future<void> _settleDb(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets("a wrong move is answered: the opponent's reply on the board, then Try again", (
    tester,
  ) async {
    // 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7#: Black's mistake was Nf6, g6 was best.
    final results = <({String cardId, bool right, bool sameMove})>[];
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      overrides: {
        mistakePuzzleServiceProvider: mistakePuzzleServiceProvider.overrideWith(
          _MateMistakePuzzleService.new,
        ),
      },
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            TrainingSessionScreen.buildRoute(
              cardIds: const IListConst(['mistake:abcdefgh:5']),
              label: 'Weekly review · 4 of 6',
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
    expect(find.text('WEEKLY REVIEW · 4 OF 6 · 1 OF 1'), findsOneWidget);

    // The game's move again: the weekly review is told.
    await playMove(tester, 'g8', 'f6', orientation: Side.black);
    await tester.pump();
    expect(results.single, (cardId: 'mistake:abcdefgh:5', right: false, sameMove: true));

    // The opponent's answer, on the board, and what it costs.
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('They answer Qxf7# · you had -0.3, now #-1'), findsOneWidget);
    expect(boardHasPiece(tester, Square.f7, Piece.whiteQueen), isTrue);

    // Try again takes both moves back.
    await tester.tap(find.byKey(const ValueKey('training-try-again')));
    await tester.pump();
    expect(boardHasPiece(tester, Square.h5, Piece.whiteQueen), isTrue);
    await _settleDb(tester);
  });

  testWidgets("a mistake: the game's move and its loss, the best move and its gain, the moves "
      'before it', (tester) async {
    // 1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6?? 4. Qxf7#: Black's mistake was Nf6, g6 was best.
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      overrides: _noEngine,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(TrainingSessionScreen.buildRoute()),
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

    // Only the game's move: its evaluation (mated after Nf6) would give the answer away.
    expect(find.text('You played Nf6 in the game'), findsOneWidget);
    expect(find.textContaining('#-1', findRichText: true), findsNothing);
    expect(find.textContaining('Best:', findRichText: true), findsNothing);

    // The moves before it, and back.
    await tester.tap(find.byTooltip('Previous move'));
    await tester.pump();
    expect(find.text('Come back to the end to play.'), findsOneWidget);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pump();
    expect(find.text('You played Nf6 in the game'), findsOneWidget);

    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Solved'), findsOneWidget);
    // Once solved, the evaluations: -0.3 before, mated after Nf6, and the best move.
    expect(find.textContaining('In your game: Nf6', findRichText: true), findsOneWidget);
    expect(find.textContaining('-0.3 → #-1', findRichText: true), findsOneWidget);
    expect(find.textContaining('Best: g6', findRichText: true), findsOneWidget);
    expect(find.textContaining('-0.4', findRichText: true), findsOneWidget);
  });

  /// Opens a session with one card: 1. e4, the user's move as White; then an imported card (1. e4
  /// e5, Nf3 as White) when [withImported].
  Future<ProviderContainer> openSession(WidgetTester tester, {bool withImported = false}) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      overrides: _noEngine,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(TrainingSessionScreen.buildRoute()),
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
        id: 'opening:1:start',
        kind: TrainingKind.opening,
        sourceId: '1',
        fen: Chess.initial.fen,
        answer: 'e2e4',
        path: const [],
        orientation: Side.white,
        title: 'My White',
      );
      if (withImported) {
        await saveTrainingCard(
          db,
          userId: fakeAuthUser.user.id,
          id: 'imported:1',
          kind: TrainingKind.imported,
          sourceId: 'screenshot',
          fen: Chess.initial.play(Move.parse('e2e4')!).play(Move.parse('e7e5')!).fen,
          answer: 'g1f3',
          path: const [],
          orientation: Side.white,
          title: 'From a screenshot',
        );
      }
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _settleDb(tester);
    return container;
  }

  testWidgets('the right move: solved with the next review, and the session is done', (
    tester,
  ) async {
    final container = await openSession(tester);
    expect(find.textContaining('My White'), findsOneWidget);
    expect(find.text('Your move: what does your repertoire play?'), findsOneWidget);
    expect(find.textContaining('Thinking 0:0'), findsOneWidget);

    await playMove(tester, 'e2', 'e4');
    await tester.pump();
    expect(find.text('Solved'), findsOneWidget);
    expect(find.textContaining('Solved in 0:0'), findsOneWidget);
    await _settleDb(tester);
    expect(find.text('Next tomorrow · right once'), findsOneWidget);
    expect(find.text('1. e4'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-analyse')), findsOneWidget);
    // It waits for Next.
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Solved'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('training-end-title'))).data,
      'Done for today.',
    );
    expect(find.text('newly learnt'), findsOneWidget);
    // The session's time, the clock stopped.
    expect(find.text('time spent'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^0:\d\d$')), findsOneWidget);
    expect(find.byKey(const ValueKey('puzzle-thinking-clock')), findsNothing);
    expect(find.text('Opening lines'), findsOneWidget);
    expect(find.text('1 of 1 right'), findsOneWidget);
    expect(find.text('100 %'), findsOneWidget);
    expect(find.text('+1 XP'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-more')), findsNothing);
    // Then what comes back tomorrow: the line just learnt.
    await _settleDb(tester);
    expect(find.text('Tomorrow: 1 due. +1 XP'), findsOneWidget);

    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      final row = (await db.query('training_card')).single;
      expect(row['reps'], 1);
    });
  });

  testWidgets('a move nearly as good as the best is right too', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      overrides: _noEngine,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(TrainingSessionScreen.buildRoute()),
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
        alsoRight: const ['d2d4'],
        path: const [],
        orientation: Side.white,
        title: 'vs opponent, move 1',
      );
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await _settleDb(tester);

    await playMove(tester, 'd2', 'd4');
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Solved'), findsOneWidget);
    expect(find.text('Best: e4 · d4 is nearly as strong'), findsOneWidget);
  });

  testWidgets('after a wrong move, the solution shows only when asked for', (tester) async {
    await openSession(tester);
    await playMove(tester, 'd2', 'd4');
    await tester.pump();
    expect(find.text('Try another move.'), findsOneWidget);
    expect(tester.widget<GameLayout>(find.byType(GameLayout)).shapes, isNull);
    await _settleDb(tester);

    // The wrong move stays on the board until Try again; wrong again: still no answer.
    await tester.tap(find.byKey(const ValueKey('training-try-again')));
    await tester.pump();
    await playMove(tester, 'g1', 'f3');
    await tester.pump();
    expect(find.text('Try another move.'), findsOneWidget);
    expect(tester.widget<GameLayout>(find.byType(GameLayout)).shapes, isNull);

    await tester.tap(find.byKey(const ValueKey('training-show-solution')));
    await tester.pump();
    expect(find.text('Play the move shown.'), findsOneWidget);
    final shapes = tester.widget<GameLayout>(find.byType(GameLayout)).shapes;
    expect(shapes?.whereType<Arrow>().single.dest, Square.e4);

    // The right move: the card comes back at the end of the review, in yellow.
    await playMove(tester, 'e2', 'e4');
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Right, after a miss'), findsOneWidget);
    expect(find.text('Comes back at the end of this review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    expect(find.text('REVIEW · RETRY 1 OF 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-retry-mark')), findsOneWidget);
    expect(find.textContaining('Missed just now · My White'), findsOneWidget);
    expect(find.text('Your move: what does your repertoire play?'), findsOneWidget);

    // Right this time: solved on the retry, but it counted as wrong; it doesn't come back again.
    await playMove(tester, 'e2', 'e4');
    await tester.pump();
    await _settleDb(tester);
    expect(find.text('Solved on the retry'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    expect(find.text('Done for today.'), findsOneWidget);
    expect(find.text('0 of 1 right'), findsOneWidget);
    expect(find.text('0 %'), findsOneWidget);
    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('solved on the retry'), findsOneWidget);
  });

  testWidgets('ending early asks first, then sums up and offers more', (tester) async {
    await openSession(tester, withImported: true);
    // End from the start, as in the prototype: nothing reviewed yet, it just leaves.
    expect(find.byKey(const ValueKey('training-end')), findsOneWidget);

    await playMove(tester, 'e2', 'e4');
    await tester.pump();
    await _settleDb(tester);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    expect(find.textContaining('From a screenshot'), findsOneWidget);

    // The ✕ asks too; keep going.
    await tester.tap(find.byKey(const ValueKey('training-close')));
    await tester.pumpAndSettle();
    expect(find.text('End the review?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-end-keep')));
    await tester.pumpAndSettle();
    expect(find.textContaining('From a screenshot'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('training-end')));
    await tester.pumpAndSettle();
    expect(find.text('End the review?'), findsOneWidget);
    expect(
      find.textContaining('1 done, 1 right first time. The 1 left stay due', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining("The puzzle on the board now doesn't count"), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-end-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('1 done.'), findsOneWidget);
    expect(find.text('still due'), findsOneWidget);
    expect(find.text('Opening lines'), findsOneWidget);
    expect(find.text('Imported'), findsNothing);
    expect(find.textContaining('The 1 left are in Due today'), findsOneWidget);

    // One more: the imported card, then done for today.
    await tester.tap(find.byKey(const ValueKey('training-more')));
    await tester.pump();
    expect(find.textContaining('From a screenshot'), findsOneWidget);
    await playMove(tester, 'g1', 'f3');
    await tester.pump();
    await _settleDb(tester);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    expect(find.text('Done for today.'), findsOneWidget);
    expect(find.text('Opening lines'), findsOneWidget);
    expect(find.text('Imported'), findsOneWidget);
    expect(find.text('1 of 1 right'), findsNWidgets(2));
    expect(find.text('+2 XP'), findsOneWidget);
    await _settleDb(tester);
  });

  for (final picked in [false, true]) {
    testWidgets("a Chess Tempo puzzle: the opponent's move first, then the line played out"
        '${picked ? ', picked for a review' : ''}', (tester) async {
      final app = await makeTestProviderScopeApp(
        tester,
        authUser: fakeAuthUser,
        overrides: _noEngine,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              TrainingSessionScreen.buildRoute(
                cardIds: picked ? const IListConst(['imported:ct']) : null,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      );
      await tester.pumpWidget(app);
      final container = ProviderScope.containerOf(tester.element(find.text('Open')));
      // 1... h6 (the opponent's) 2. Ra8+ Kh7 3. Rbb8.
      const before = '6k1/5ppp/8/8/8/8/5PPP/RR4K1 b - - 0 1';
      await tester.runAsync(() async {
        final db = await container.read(knightlyDatabaseProvider.future);
        await saveTrainingCard(
          db,
          userId: fakeAuthUser.user.id,
          id: 'imported:ct',
          kind: TrainingKind.imported,
          sourceId: 'chessTempo',
          fen: Chess.fromSetup(Setup.parseFen(before)).play(Move.parse('h7h6')!).fen,
          answer: 'a1a8',
          path: const [],
          orientation: Side.white,
          title: 'Chess Tempo',
          setup: (fen: before, move: 'h7h6'),
          line: const ['g8h7', 'b1b8'],
        );
      });
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text("The opponent's move…"), findsOneWidget);
      await _settleDb(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Find the best move.'), findsOneWidget);

      await playMove(tester, 'a1', 'a8');
      await tester.pump();
      expect(find.text('Right. Find the next move.'), findsOneWidget);
      expect(find.text('Solved'), findsNothing);
      // The opponent's reply, then a miss, then the right move.
      await tester.pump(const Duration(seconds: 1));
      await playMove(tester, 'g2', 'g3');
      await tester.pump();
      expect(find.text('Try another move.'), findsOneWidget);
      await _settleDb(tester);
      await tester.tap(find.byKey(const ValueKey('training-try-again')));
      await tester.pump();
      await playMove(tester, 'b1', 'b8');
      await tester.pump();
      expect(find.text('Right, after a miss'), findsOneWidget);
      expect(find.text('2. Ra8+ Kh7 3. Rbb8'), findsOneWidget);

      await tester.runAsync(() async {
        final db = await container.read(knightlyDatabaseProvider.future);
        final row = (await db.query('training_card')).single;
        expect(row['lapses'], 1);
      });
    });
  }
}
