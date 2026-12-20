import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';

import '../../test_provider_scope.dart';

PdfDiagram _diagram(int page, int index, {bool sure = true}) => (
  page: page,
  index: index,
  box: const Rect.fromLTRB(0.1, 0.1, 0.5, 0.4),
  placement: '6k1/5ppp/8/8/8/8/5PPP/R5K1',
  orientation: Side.white,
  toPlay: Side.white,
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
}
