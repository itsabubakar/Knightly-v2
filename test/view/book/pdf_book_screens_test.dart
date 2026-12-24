import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_provider_scope.dart';

PdfDiagram _diagram(int page, int index, {bool sure = true, Side? toPlay = Side.white}) => (
  page: page,
  index: index,
  box: const Rect.fromLTRB(0.1, 0.1, 0.5, 0.4),
  placement: '6k1/5ppp/8/8/8/8/5PPP/R5K1',
  orientation: Side.white,
  toPlay: toPlay,
  sure: sure,
  unsure: sure ? const IListConst([]) : const IListConst(['d1']),
);

void main() {
  testWidgets('all diagrams: puzzles ticked, the ones to check apart', (tester) async {
    final diagrams = [_diagram(45, 0), _diagram(45, 1, sure: false), _diagram(46, 0)].toIList();
    final app = await makeTestProviderScopeApp(
      tester,
      home: const PdfDiagramsScreen(bookId: 'b1'),
      overrides: {
        bookDiagramsProvider: bookDiagramsProvider.overrideWith((ref, id) => diagrams),
        bookPuzzleIdsProvider: bookPuzzleIdsProvider.overrideWith(
          (ref, id) => {bookPuzzleId('b1', diagramFen(diagrams.first))}.lock,
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    expect(find.text('All diagrams · 3'), findsOneWidget);
    // The three diagrams share a position here: all three count as the puzzle made.
    expect(find.text('Puzzles 3'), findsOneWidget);
    expect(find.text('To check 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('diagrams-45-1')), findsOneWidget);

    // No last diagram marked yet.
    expect(find.byKey(const ValueKey('book-last-diagram-dot')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('diagrams-filter-toCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('diagrams-45-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('diagrams-45-0')), findsNothing);
    expect(find.byKey(const ValueKey('diagrams-46-0')), findsNothing);
  });

  testWidgets('all diagrams: the last diagram marked with a dot', (tester) async {
    final diagrams = [_diagram(45, 0), _diagram(46, 0)].toIList();
    final app = await makeTestProviderScopeApp(
      tester,
      home: const PdfDiagramsScreen(bookId: 'b1'),
      overrides: {
        bookDiagramsProvider: bookDiagramsProvider.overrideWith((ref, id) => diagrams),
        bookLastDiagramProvider: bookLastDiagramProvider.overrideWith((ref, id) => '46:0'),
      },
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('diagrams-46-0')),
        matching: find.byKey(const ValueKey('book-last-diagram-dot')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('book-last-diagram-dot')), findsOneWidget);
  });

  testWidgets('a diagram open when the book is closed stays open; back to the page, none', (
    tester,
  ) async {
    final diagram = _diagram(70, 2);
    final readingTime = ValueNotifier(const Duration(minutes: 3, seconds: 5));
    addTearDown(readingTime.dispose);
    // The library, then the book's page, then the diagram above it.
    final app = await makeTestProviderScopeApp(
      tester,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  PdfDiagramScreen.buildRoute(
                    bookId: 'b1',
                    bookTitle: 'Tactics Workbook',
                    diagram: diagram,
                    onShown: (_) {},
                    readingTime: readingTime,
                  ),
                ),
                child: const Text('The page'),
              ),
            ),
          ),
          child: const Text('The library'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    final container = ProviderScope.containerOf(tester.element(find.text('The library')));
    final library = container.read(bookLibraryProvider);
    Future<String?> open() => tester.runAsync<String?>(() => library.openDiagram('b1'));
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('The library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The page'));
    await settle();
    expect(await open(), '70:2');
    // The time reading the book, from the page's clock.
    expect(find.text('3:05'), findsOneWidget);

    // Back to the page: no diagram open.
    await tester.tap(find.byKey(const ValueKey('diagram-close')));
    await settle();
    expect(find.text('The page'), findsOneWidget);
    expect(await open(), isNull);

    // The book closed from the diagram: back to the library, the diagram kept.
    await tester.tap(find.text('The page'));
    await settle();
    await tester.tap(find.byKey(const ValueKey('diagram-close-book')));
    await settle();
    expect(find.text('The library'), findsOneWidget);
    expect(await open(), '70:2');
  });

  group('a diagram opened', () {
    /// Opens [diagram] (saved in the book) on its screen.
    Future<void> open(WidgetTester tester, PdfDiagram diagram) async {
      final app = await makeTestProviderScopeApp(
        tester,
        home: PdfDiagramScreen(
          bookId: 'b1',
          bookTitle: 'Tactics Workbook',
          diagram: diagram,
          onShown: (_) {},
        ),
      );
      await tester.pumpWidget(app);
      final container = ProviderScope.containerOf(tester.element(find.byType(PdfDiagramScreen)));
      await tester.runAsync(
        () => container.read(bookLibraryProvider).saveDiagrams('b1', diagram.page, [diagram]),
      );
      await tester.pumpAndSettle();
    }

    String text(WidgetTester tester, String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).data!;

    testWidgets('read for sure: its side to play, and the actions', (tester) async {
      await open(tester, _diagram(70, 2));
      expect(find.text('Diagram 3 · p 71'), findsOneWidget);
      expect(text(tester, 'diagram-title'), 'White to play');
      expect(text(tester, 'diagram-status'), 'Read from the page · sure of every square');
      for (final key in ['book-make-puzzle', 'book-analyse', 'book-vs-computer', 'diagram-edit']) {
        expect(find.byKey(ValueKey(key)), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('diagram-to-play')), findsNothing);
    });

    testWidgets('no side to play on the page: asked first, then the actions', (tester) async {
      await open(tester, _diagram(70, 0, toPlay: null));
      expect(text(tester, 'diagram-title'), 'Who plays?');
      expect(find.byKey(const ValueKey('book-make-puzzle')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('diagram-to-play-black')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(text(tester, 'diagram-title'), 'Black to play');
      expect(find.byKey(const ValueKey('book-make-puzzle')), findsOneWidget);
    });

    testWidgets('marked as the last diagram, then the mark removed', (tester) async {
      await open(tester, _diagram(70, 2));
      Icon dot() => tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('book-last-diagram')),
          matching: find.byType(Icon),
        ),
      );
      expect(dot().icon, Icons.circle_outlined);

      final container = ProviderScope.containerOf(tester.element(find.byType(PdfDiagramScreen)));
      for (final (mark, icon) in [('70:2', Icons.circle), (null, Icons.circle_outlined)]) {
        await tester.tap(find.byKey(const ValueKey('book-last-diagram')));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
        expect(dot().icon, icon);
        expect(
          await tester.runAsync(() => container.read(bookLastDiagramProvider('b1').future)),
          mark,
        );
      }
    });

    testWidgets("a square to check: circled, then It's right", (tester) async {
      await open(tester, _diagram(36, 1, sure: false));
      expect(text(tester, 'diagram-title'), 'Is this the position?');
      expect(text(tester, 'diagram-status'), '1 square to check: d1, circled');
      expect(find.byKey(const ValueKey('book-analyse')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('diagram-right')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(text(tester, 'diagram-title'), 'White to play');
      expect(find.byKey(const ValueKey('book-analyse')), findsOneWidget);
    });
  });
}
