import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/book/book_reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

const List<ReaderBlock> _blocks = [
  (text: 'Game 1', heading: true, image: null),
  (text: '1 e4 e5 2 Nf3 Nc6', heading: false, image: null),
  (text: 'Now 2...d6 is quieter.', heading: false, image: null),
];

OpenedBook _opened() => (
  book: (
    title: 'Classic Games',
    author: 'A. Writer',
    cover: null,
    blocks: _blocks.toIList(),
    images: const IMapConst({}),
  ),
  text: annotateBookText([for (final b in _blocks) (text: b.text, heading: b.heading)]),
);

void main() {
  testWidgets('a move tapped shows its position; the board steps through the moves', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    // No board until a move is tapped.
    expect(find.byKey(const ValueKey('book-board')), findsNothing);
    final text = _opened().text;
    final nf3 = text.moves.indexWhere((m) => m.line.length == 3);
    await tester.tap(find.byKey(ValueKey('book-move-$nf3')));
    await tester.pump();
    expect(find.byKey(const ValueKey('book-board')), findsOneWidget);
    expect(_label(tester), '2. ♘f3');

    await tester.tap(find.byKey(const ValueKey('book-board-next')));
    await tester.pump();
    expect(_label(tester), '2… ♘c6');

    // The line in the prose: played from the game after 2 Nf3.
    await tester.tap(find.byKey(const ValueKey('book-board-next')));
    await tester.pump();
    expect(_label(tester), '2… d6');

    await tester.tap(find.byKey(const ValueKey('book-board-previous')));
    await tester.pump();
    expect(_label(tester), '2… ♘c6');

    await tester.tap(find.byKey(const ValueKey('book-board-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('book-board')), findsNothing);
  });

  testWidgets('the board left open when the book is closed opens again with it', (tester) async {
    // The reader keeps the screen on: no plugin in tests.
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(BookReaderScreen)));
    final library = container.read(bookLibraryProvider);
    Future<String?> open() => tester.runAsync<String?>(() => library.openDiagram('b1'));

    final nf3 = _opened().text.moves.indexWhere((m) => m.line.length == 3);
    await tester.tap(find.byKey(ValueKey('book-move-$nf3')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(await open(), 'move:$nf3');

    // Closed: none.
    await tester.tap(find.byKey(const ValueKey('book-board-close')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(await open(), isNull);

    // Left open, then the book opened again: on the board.
    await tester.runAsync(() => library.setOpenDiagram('b1', 'move:$nf3'));
    Navigator.of(tester.element(find.byType(BookReaderScreen)))
        .push(MaterialPageRoute<void>(builder: (_) => const BookReaderScreen(bookId: 'b1')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-board')), findsOneWidget);
    expect(_label(tester), '2. ♘f3');
  });

  testWidgets('your own moves from the book position, then back to the book', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final nc6 = _opened().text.moves.indexWhere((m) => m.line.length == 4);
    await tester.tap(find.byKey(ValueKey('book-move-$nc6')));
    await tester.pump();

    // After 2...Nc6, White tries 3 Bc4 and Black answers 3...Nf6.
    await playMove(tester, 'f1', 'c4');
    await playMove(tester, 'g8', 'f6');
    expect(_yourLine(tester), 'Your line: 3. ♗c4 ♘f6');
    expect(_label(tester), '2… ♘c6');

    await tester.tap(find.byKey(const ValueKey('book-take-back')));
    await tester.pump();
    expect(_yourLine(tester), 'Your line: 3. ♗c4');

    await tester.tap(find.byKey(const ValueKey('book-back-to-book')));
    await tester.pump();
    expect(find.byKey(const ValueKey('book-your-line')), findsNothing);

    // Another move of the book drops your line too.
    await playMove(tester, 'f1', 'b5');
    expect(_yourLine(tester), 'Your line: 3. ♗b5');
    await tester.tap(find.byKey(const ValueKey('book-board-next')));
    await tester.pump();
    expect(find.byKey(const ValueKey('book-your-line')), findsNothing);
    // The engine stays hidden until asked for.
    expect(find.byKey(const ValueKey('book-show-engine')), findsOneWidget);
  });

  testWidgets('a note on a move: written from the board, marked in the text, listed', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final nf3 = _opened().text.moves.indexWhere((m) => m.line.length == 3);
    await tester.tap(find.byKey(ValueKey('book-move-$nf3')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('book-add-note')));
    await tester.pumpAndSettle();
    expect(find.text('Note on 2. Nf3'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('book-note-input')), 'Why not Bc4?');
    await tester.tap(find.byKey(const ValueKey('book-note-save')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('book-note')),
        matching: find.text('Why not Bc4?'),
      ),
      findsOneWidget,
    );
    // Marked in the text.
    expect(
      find.descendant(of: find.byKey(ValueKey('book-move-$nf3')), matching: find.text('♘f3✎')),
      findsOneWidget,
    );
    // Listed in the contents.
    await tester.tap(find.byKey(const ValueKey('book-contents')));
    await tester.pumpAndSettle();
    expect(find.text('Notes 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('book-contents-tab-2')));
    await tester.pumpAndSettle();
    expect(find.text('2. ♘f3: Why not Bc4?'), findsOneWidget);
  });

  testWidgets('make a puzzle: the book position, its next move to find, in Training', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      authUser: fakeAuthUser,
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final nf3 = _opened().text.moves.indexWhere((m) => m.line.length == 3);
    await tester.tap(find.byKey(ValueKey('book-move-$nf3')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('book-make-puzzle')));
    await tester.pumpAndSettle();
    expect(find.text('Puzzle saved'), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(BookReaderScreen)));
    final cards = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id, kind: TrainingKind.book);
    }))!;
    expect(cards, hasLength(1));
    final card = cards.single;
    // After 1 e4 e5 2 Nf3: the book plays 2...Nc6.
    expect(card.answer, 'b8c6');
    expect(card.orientation, Side.black);
    expect(card.sourceId, 'b1');
    expect(card.path, ['e2e4', 'e7e5', 'g1f3']);
    expect(card.title, endsWith(' · 2. Nf3'));

    // Tapping it again undoes it.
    await tester.tap(find.byKey(const ValueKey('book-make-puzzle')));
    await tester.pumpAndSettle();
    expect(find.text('Puzzle'), findsOneWidget);
    final left = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id, kind: TrainingKind.book);
    }))!;
    expect(left, isEmpty);
  });

  testWidgets('your line shows what the book went on with', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final e5 = _opened().text.moves.indexWhere((m) => m.line.length == 2);
    await tester.tap(find.byKey(ValueKey('book-move-$e5')));
    await tester.pump();
    expect(find.byKey(const ValueKey('book-book-line')), findsNothing);

    await playMove(tester, 'f1', 'c4');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('book-book-line'))).data,
      'The book went 2. ♘f3 ♘c6',
    );
  });

  testWidgets('search the book: a move however it is printed, opened on the board', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('book-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('book-search-moves')));
    await tester.enterText(find.byKey(const ValueKey('book-search-input')), '♘c6');
    await tester.pumpAndSettle();
    expect(find.text('1 place'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('book-search-hit-0')));
    await tester.pumpAndSettle();
    expect(_label(tester), '2… ♘c6');

    // Words in the text.
    await tester.tap(find.byKey(const ValueKey('book-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('book-search-input')), 'quieter');
    await tester.pumpAndSettle();
    expect(find.text('1 place'), findsOneWidget);
  });

  testWidgets('the footer: where the reader is, the time reading, the bookmark of the place', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('book-footer'))).data, 'Game 1 · 0 %');
    // The time reading, counted as study time.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('0:03'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('book-bookmark')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('book-contents')));
    await tester.pumpAndSettle();
    expect(find.text('Bookmarks 1'), findsOneWidget);
    expect(find.text('You are here'), findsOneWidget);
  });

  testWidgets('make a puzzle signed out: nothing saved, the user told to sign in', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final nf3 = _opened().text.moves.indexWhere((m) => m.line.length == 3);
    await tester.tap(find.byKey(ValueKey('book-move-$nf3')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('book-make-puzzle')));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to keep puzzles.'), findsOneWidget);
    expect(find.text('Puzzle'), findsOneWidget);
  });

  testWidgets('guess the move: the book move shown after each guess, the guesses counted', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookReaderScreen(bookId: 'b1'),
      overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final e5 = _opened().text.moves.indexWhere((m) => m.line.length == 2);
    await tester.tap(find.byKey(ValueKey('book-move-$e5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('book-guess-toggle')));
    await tester.pump();
    expect(_guess(tester), 'Your guess: play the next move');

    // The book plays 2 Nf3: a right guess.
    await playMove(tester, 'g1', 'f3');
    expect(_guess(tester), 'Right: ♘f3');
    await tester.tap(find.byKey(const ValueKey('book-board-next')));
    await tester.pump();

    // The book plays 2...Nc6: a wrong guess.
    await playMove(tester, 'b8', 'a6');
    expect(_guess(tester), 'The book plays ♘c6');
    expect(find.text('Guess the move: 1 of 2'), findsOneWidget);
    // Not your line: the guess isn't kept as one.
    expect(find.byKey(const ValueKey('book-your-line')), findsNothing);
  });
}

String _guess(WidgetTester tester) =>
    (tester.widget(find.byKey(const ValueKey('book-guess'))) as Text).data!;

String _label(WidgetTester tester) =>
    (tester.widget(find.byKey(const ValueKey('book-board-move'))) as Text).data!;

String _yourLine(WidgetTester tester) =>
    (tester.widget(find.byKey(const ValueKey('book-your-line'))) as Text).data!;
