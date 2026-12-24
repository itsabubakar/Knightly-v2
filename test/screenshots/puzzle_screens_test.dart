// Knightly: renders the puzzle screens at a phone's size, with the app's fonts and dark theme, to
// compare them with the design prototype (design/knightly-minimal-mono.html). Not a test of
// behaviour: run it on its own, it writes PNGs to build/screenshots/. Then put them next to the
// prototype's screens (build/screenshots/compare/index.html):
//
//   flutter test test/screenshots/puzzle_screens_test.dart
//   python scripts/compare_screens.py
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_tab_screen.dart';
import 'package:lichess_mobile/src/view/training/training_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/view/training/your_puzzles_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../model/auth/fake_auth_storage.dart';
import '../test_helpers.dart';
import 'screenshot_helpers.dart';

void main() {
  setUpAll(loadScreenshotFonts);

  testWidgets('the review', (tester) async {
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(TrainingSessionScreen.buildRoute()),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    // 1. e4 e5 2. Qh5 Nc6 3. Bc4 and Black played Nf6?? (g6 was best); a Chess Tempo problem with
    // the opponent's move first; a book diagram.
    const path = ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4'];
    const before = '6k1/5ppp/8/8/8/8/5PPP/RR4K1 b - - 0 1';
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
        sourceId: 'chessTempo',
        fen: Chess.fromSetup(Setup.parseFen(before)).play(Move.parse('h7h6')!).fen,
        answer: 'a1a8',
        path: const [],
        orientation: Side.white,
        title: 'Chess Tempo · 21 Dec',
        setup: (fen: before, move: 'h7h6'),
        line: const ['g8h7', 'b1b8'],
      );
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, '01-review-mistake');

    // A wrong move, then the solution shown.
    await playMove(tester, 'a7', 'a6', orientation: Side.black);
    await tester.pump();
    await shoot(tester, '02-wrong');
    await tester.tap(find.byKey(const ValueKey('training-show-solution')));
    await tester.pump();
    await shoot(tester, '03-solution-shown');
    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await shoot(tester, '04-right-after-miss');

    // The Chess Tempo problem: the opponent's move, then the line.
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await shoot(tester, '05-ct-setting-up');
    await tester.pump(const Duration(seconds: 1));
    await shoot(tester, '06-ct-to-play');
    await playMove(tester, 'a1', 'a8');
    await tester.pump();
    await shoot(tester, '07-ct-next-move');
    await tester.pump(const Duration(seconds: 1));
    await playMove(tester, 'b1', 'b8');
    await tester.pump();
    await shoot(tester, '08-ct-solved');

    // The missed puzzle comes back at the end, then the summary.
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await shoot(tester, '09-missed-comes-back');
    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await settleScreenshot(tester);
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await shoot(tester, '13-done-for-today');
  });

  testWidgets('ending early', (tester) async {
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(TrainingSessionScreen.buildRoute()),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      for (final (i, (fen, answer)) in [
        (Chess.initial.fen, 'e2e4'),
        (Chess.initial.play(Move.parse('e2e4')!).play(Move.parse('e7e5')!).fen, 'g1f3'),
        (Chess.initial.play(Move.parse('d2d4')!).play(Move.parse('d7d5')!).fen, 'c2c4'),
      ].indexed) {
        await saveTrainingCard(
          db,
          userId: fakeAuthUser.user.id,
          id: 'imported:$i',
          kind: TrainingKind.imported,
          sourceId: 'screenshot',
          fen: fen,
          answer: answer,
          path: const [],
          orientation: Side.white,
          title: 'From a screenshot',
        );
      }
    });
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settleScreenshot(tester);
    await playMove(tester, 'e2', 'e4');
    await tester.pump();
    await shoot(tester, '10-solved');
    await tester.tap(find.byKey(const ValueKey('training-next')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('training-end')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, '11-end-sheet');
    await tester.tap(find.byKey(const ValueKey('training-end-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, '12-ended-early');
  });
  testWidgets('the lists', (tester) async {
    await tester.pumpWidget(await screenshotApp(tester, const PuzzleTabScreen()));
    final container = ProviderScope.containerOf(tester.element(find.byType(PuzzleTabScreen)));
    // Puzzles from games and imported ones: due, being learnt, learnt, some missed again and again.
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      final now = DateTime.now();
      const openings = [
        ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4'],
        ['d2d4', 'd7d5', 'c2c4', 'e7e6', 'b1c3'],
        ['e2e4', 'c7c5', 'g1f3', 'd7d6', 'd2d4'],
        ['c2c4', 'e7e5', 'b1c3', 'g8f6', 'g2g3'],
        ['e2e4', 'e7e6', 'd2d4', 'd7d5', 'b1c3'],
        ['d2d4', 'g8f6', 'c2c4', 'g7g6', 'b1c3'],
      ];
      const opponents = ['Tomas_R', 'kasparov_fan', 'Mira88', 'LeoN', 'quietbishop', 'Hana'];
      // (reps, lapses, days until due, interval): due, missed often, learning, learnt.
      const schedules = [(0, 0, 0, 0), (2, 3, -1, 1), (1, 1, 2, 3), (3, 0, 25, 30)];
      var i = 0;
      Future<void> add(String id, TrainingKind kind, String title, List<String> path) async {
        Position position = Chess.initial;
        for (final uci in path) {
          position = position.play(Move.parse(uci)!);
        }
        await saveTrainingCard(
          db,
          userId: fakeAuthUser.user.id,
          id: id,
          kind: kind,
          sourceId: kind == TrainingKind.mistake ? 'game$i' : 'screenshot',
          fen: position.fen,
          answer: 'a7a6',
          path: kind == TrainingKind.mistake ? path : const [],
          orientation: Side.black,
          title: title,
        );
        final (reps, lapses, dueIn, interval) = schedules[i % schedules.length];
        await db.update(
          'training_card',
          {
            'reps': reps,
            'lapses': lapses,
            'intervalDays': interval.toDouble(),
            'dueAt': now.add(Duration(days: dueIn)).millisecondsSinceEpoch,
            if (reps > 0)
              'firstReviewedAt': now.subtract(const Duration(days: 40)).millisecondsSinceEpoch,
            if (reps > 0)
              'lastReviewedAt': now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        i++;
      }

      for (final (n, path) in openings.indexed) {
        await add('mistake:g$n:5', TrainingKind.mistake, 'vs ${opponents[n]}, move 3', path);
      }
      await add('imported:ct', TrainingKind.imported, 'Chess Tempo · 21 Dec', openings[0]);
      await add('imported:shot', TrainingKind.imported, 'From a screenshot', openings[1]);
      await add('book:logical:12', TrainingKind.book, 'Logical Chess · p. 12', openings[2]);
    });
    await settleScreenshot(tester);
    await shoot(tester, '20-train-tab');

    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    Future<void> open(Route<void> route, String name) async {
      navigator.push(route);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await shoot(tester, name);
    }

    await open(YourPuzzlesScreen.buildRoute(), '21-your-puzzles');
    await tester.tap(find.byKey(const ValueKey('your-puzzles-review')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, '22-start-sheet');
    navigator.pop();
    await tester.pump(const Duration(milliseconds: 500));

    await open(FromYourGamesScreen.buildRoute(), '23-from-your-games');
    navigator.pop();
    await tester.pump(const Duration(milliseconds: 500));
    await open(ImportedPuzzlesScreen.buildRoute(), '24-imported');
  });
}
