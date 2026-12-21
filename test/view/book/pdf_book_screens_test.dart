import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';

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

    await tester.tap(find.byKey(const ValueKey('diagrams-filter-toCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('diagrams-45-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('diagrams-45-0')), findsNothing);
    expect(find.byKey(const ValueKey('diagrams-46-0')), findsNothing);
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
