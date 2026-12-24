import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/shared_pgn_service.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/view/training/puzzle_detail_screen.dart';
import 'package:lichess_mobile/src/view/training/your_puzzles_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// A position with one good move: Ra8 mates.
const _fen = '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1';

void main() {
  testWidgets('no puzzles yet: a button to add the first one', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const YourPuzzlesScreen(),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('your-puzzles-add-first')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('your-puzzles-add')));
    await tester.pumpAndSettle();
    // As on the Train tab: a screenshot, a book, a position in analysis, or one set up.
    expect(find.byKey(const ValueKey('add-puzzle-screenshot')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-puzzle-book')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-puzzle-position')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-puzzle-set-up')), findsOneWidget);
  });

  testWidgets('a new puzzle, its answer played: saved as imported, then counted', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const NewPuzzleScreen(fen: _fen),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('new-puzzle-title'))).data,
      'White to play',
    );

    await tester.tap(find.text('Play it myself'));
    await tester.pump();
    await playMove(tester, 'a1', 'a8');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('new-puzzle-answer'))).data,
      '1. Ra8# · your answer',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('new-puzzle-from-chessTempo')));
    await tester.tap(find.byKey(const ValueKey('new-puzzle-from-chessTempo')));
    await tester.pump();
    // Lets the engine's search (started on opening) run out.
    await tester.pump(const Duration(seconds: 10));
    await tester.ensureVisible(find.byKey(const ValueKey('new-puzzle-save')));
    await tester.tap(find.byKey(const ValueKey('new-puzzle-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-saved-title')), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
    final cards = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id, kind: TrainingKind.imported);
    }))!;
    expect(cards, hasLength(1));
    expect(cards.single.answer, 'a1a8');
    expect(cards.single.sourceId, 'chessTempo');
    expect(cards.single.orientation, Side.white);
    expect(cards.single.title, startsWith('Chess Tempo · '));

    final puzzles = (await tester.runAsync(() => container.read(yourPuzzlesProvider.future)))!;
    expect(puzzles.byKind[TrainingKind.imported]?.total, 1);
    expect(puzzles.toReview, hasLength(1));
  });

  testWidgets("a Chess Tempo problem shared: saved with the opponent's move and the main line", (
    tester,
  ) async {
    const text = '''
[Event "CT Problem"]
[Site "Chesstempo.com"]
[White "player"]
[Black "125891"]
[SetUp "1"]
[FEN "2R5/6pk/4pn2/q6p/8/3rPPP1/1B2Q2P/5K2 b - - 0 0"]

1...Rd2 1.Bc3 Rxe2 2.Bxa5 ( 2.Bxa5 {[%eval 22,18]} Rxe3 3.Rc3 Rxc3 4.Bxc3 Kg6 5.Ke2 Kf5 6.Bxf6 Kxf6 7.Kd3 Ke5 8.Kc4 g5 9.Kc5 Kf5 10.Kd6 h4 ) *
''';
    final app = await makeTestProviderScopeApp(
      tester,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () {
            final shared = sharedPosition(text)!;
            showPositionSheet(
              context,
              shared.position,
              source: shared.source,
              setup: shared.setup,
              answer: shared.answer,
              line: shared.line,
            );
          },
          child: const Text('Share'),
        ),
      ),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('picture-make-puzzle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Chess Tempo's"), findsOneWidget);
    // Lets the engine's search (started on opening) run out.
    await tester.pump(const Duration(seconds: 10));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('new-puzzle-save')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const ValueKey('new-puzzle-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-saved-title')), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
    final card = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id, kind: TrainingKind.imported);
    }))!.single;
    expect(card.setup?.move, 'd3d2');
    expect(card.answer, 'b2c3');
    expect(card.orientation, Side.white);
    // Rxe2, then the user's Bxa5: the variation after it (to 10.Kd6 h4) is left out.
    expect(card.line.toList(), ['d2e2', 'c3a5']);
  });

  /// Lets the database's work (real time) and the providers' reloads (frames) take turns until
  /// the list is drawn again: a provider can't be awaited in real time, its reload is scheduled on
  /// the test's clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Opens the Imported list with three puzzles: one from Chess Tempo missed twice, one from
  /// elsewhere, and one from a book.
  Future<ProviderContainer> openImported(WidgetTester tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const ImportedPuzzlesScreen(),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      final userId = fakeAuthUser.user.id;
      await saveTrainingCard(
        db,
        userId: userId,
        id: 'imported:tempo',
        kind: TrainingKind.imported,
        sourceId: PuzzleSource.chessTempo.name,
        fen: _fen,
        answer: 'a1a8',
        path: const [],
        orientation: Side.white,
        title: 'Chess Tempo · 3 Dec',
      );
      await db.update(
        'training_card',
        {'lapses': 2, 'firstReviewedAt': 0},
        where: 'id = ?',
        whereArgs: ['imported:tempo'],
      );
      await saveTrainingCard(
        db,
        userId: userId,
        id: 'imported:other',
        kind: TrainingKind.imported,
        sourceId: PuzzleSource.other.name,
        fen: _fen,
        answer: 'a1a8',
        path: const [],
        orientation: Side.white,
        title: 'Other · 4 Dec',
      );
      await saveTrainingCard(
        db,
        userId: userId,
        id: 'book:b1:x',
        kind: TrainingKind.book,
        sourceId: 'b1',
        fen: _fen,
        answer: 'a1a8',
        path: const [],
        orientation: Side.white,
        title: 'Tactics Workbook · Ex. 37',
      );
    });
    container.invalidate(yourPuzzlesProvider);
    await settle(tester);
    return container;
  }

  Finder row(String id) => find.byKey(ValueKey('imported-puzzle-$id'));

  testWidgets('imported: the puzzles themselves, filtered by missed most, source and book', (
    tester,
  ) async {
    await openImported(tester);
    expect(row('imported:tempo'), findsOneWidget);
    expect(row('imported:other'), findsOneWidget);
    expect(row('book:b1:x'), findsOneWidget);
    expect(find.text('Tactics Workbook · Ex. 37'), findsOneWidget);
    expect(find.text('All 3'), findsOneWidget);
    expect(find.text('Chess Tempo 1'), findsOneWidget);
    expect(find.text('Books 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('imported-filter-missed')));
    await tester.pumpAndSettle();
    expect(row('imported:tempo'), findsOneWidget);
    expect(row('imported:other'), findsNothing);
    expect(row('book:b1:x'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('imported-filter-books')));
    await tester.pumpAndSettle();
    expect(row('book:b1:x'), findsOneWidget);
    expect(row('imported:tempo'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('imported-filter-other')));
    await tester.pumpAndSettle();
    expect(row('imported:other'), findsOneWidget);
    expect(row('book:b1:x'), findsNothing);
    expect(find.byKey(const ValueKey('imported-practise')), findsOneWidget);
  });

  testWidgets('held down: a sheet to practise, open, edit or delete it', (tester) async {
    await openImported(tester);
    // A book's puzzle: no edit.
    await tester.longPress(row('book:b1:x'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-actions-practise')), findsOneWidget);
    expect(find.byKey(const ValueKey('puzzle-actions-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('puzzle-actions-edit')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.longPress(row('imported:other'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-actions-edit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('puzzle-actions-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('puzzle-delete-confirm')));
    await settle(tester);
    expect(row('imported:other'), findsNothing);
    expect(row('imported:tempo'), findsOneWidget);
  });

  testWidgets('review: which kinds and how many, then the session', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const YourPuzzlesScreen(),
      authUser: fakeAuthUser,
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      for (final (id, kind) in [
        ('mistake:g:1', TrainingKind.mistake),
        ('imported:1', TrainingKind.imported),
        ('imported:2', TrainingKind.imported),
      ]) {
        await saveTrainingCard(
          db,
          userId: fakeAuthUser.user.id,
          id: id,
          kind: kind,
          sourceId: 'x',
          fen: _fen,
          answer: 'a1a8',
          path: const [],
          orientation: Side.white,
          title: id,
        );
      }
    });
    container.invalidate(yourPuzzlesProvider);
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('your-puzzles-review')));
    await tester.pumpAndSettle();
    expect(find.text('From your games · 1'), findsOneWidget);
    expect(find.text('Imported · 2'), findsOneWidget);
    expect(find.text('All 3'), findsOneWidget);

    // Only the imported ones.
    await tester.tap(find.byKey(const ValueKey('review-kind-From your games')));
    await tester.pumpAndSettle();
    expect(find.text('All 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-start')));
    await settle(tester);
    expect(find.text('REVIEW · 1 OF 2'), findsOneWidget);
  });

  testWidgets('a puzzle opened: solution hidden until asked for, then deleted', (tester) async {
    final container = await openImported(tester);
    await tester.tap(row('imported:tempo'));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzleDetailScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('puzzle-detail-solution')), findsNothing);
    expect(find.byKey(const ValueKey('puzzle-detail-edit')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('puzzle-detail-reveal')));
    await tester.tap(find.byKey(const ValueKey('puzzle-detail-reveal')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('puzzle-detail-solution'))).data,
      'Solution: 1. Ra8#',
    );

    await tester.tap(find.byKey(const ValueKey('puzzle-detail-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('puzzle-delete-confirm')));
    await settle(tester);
    expect(find.byType(PuzzleDetailScreen), findsNothing);
    expect(row('imported:tempo'), findsNothing);
    expect(row('imported:other'), findsOneWidget);

    final cards = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id);
    }))!;
    expect([for (final card in cards) card.id], isNot(contains('imported:tempo')));
    expect(cards, hasLength(2));
  });

  testWidgets('a book puzzle has no edit', (tester) async {
    await openImported(tester);
    await tester.tap(row('book:b1:x'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-detail-edit')), findsNothing);
    expect(find.byKey(const ValueKey('puzzle-detail-delete')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('puzzle-detail-practise'), skipOffstage: false),
      findsOneWidget,
    );
  });
}
