// Knightly: renders the weekly review's end, a correspondence premove and a book's last diagram at
// a phone's size, to compare with the design prototype. Not a test of behaviour: run it on its
// own, it writes PNGs to build/screenshots/. Then:
//
//   flutter test test/screenshots/other_screens_test.dart
//   python scripts/compare_screens.py 3
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart' hide File;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/board_api/board_api.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';
import 'package:lichess_mobile/src/view/game/game_screen.dart';
import 'package:lichess_mobile/src/view/game/game_screen_providers.dart';
import 'package:lichess_mobile/src/view/review/weekly_review_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../model/board_api/fake_board_api.dart';
import '../network/fake_http_client_factory.dart';
import '../test_helpers.dart';
import 'screenshot_helpers.dart';

/// A diagram of page [page] of a PDF book.
PdfDiagram _diagram(int page, int index, String placement) => (
  page: page,
  index: index,
  box: const Rect.fromLTRB(0.1, 0.1, 0.5, 0.4),
  placement: placement,
  orientation: Side.white,
  toPlay: Side.white,
  sure: true,
  unsure: const IListConst([]),
);

void main() {
  setUpAll(loadScreenshotFonts);

  testWidgets('the weekly review: the plan, saving, done', (tester) async {
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const WeeklyReviewScreen(),
        // An empty week: no games from lichess.
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
          ),
        },
      ),
    );
    await settleScreenshot(tester);
    for (var i = 0; i < 8 && find.text('The plan.').evaluate().isEmpty; i++) {
      await tester.tap(find.byKey(const ValueKey('weekly-next')));
      await tester.pump();
    }
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('weekly-finish')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await shoot(tester, '30-weekly-plan');
    await tester.tap(find.byKey(const ValueKey('weekly-finish')));
    await tester.pump();
    // Before the database answers.
    await shoot(tester, '30b-weekly-saving', settle: false);
    await shoot(tester, '31-weekly-done');
  });

  testWidgets('a correspondence premove', (tester) async {
    // The game keeps the screen on: no plugin in tests.
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    // The game as Knightly plays it: through the Board API.
    final api = FakeBoardApi();
    addTearDown(api.close);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const GameScreen(source: ExistingGameSource(GameFullId('abcdefghwxyz'))),
        overrides: {
          useBoardApiProvider: useBoardApiProvider.overrideWithValue(true),
          showRatingsPrefProvider: showRatingsPrefProvider.overrideWith((ref) => ShowRatings.yes),
          kidModeProvider: kidModeProvider.overrideWith((ref) => false),
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(api.client),
          ),
        },
      ),
    );
    api.gameLines.add(
      gameFullJson(
        moves: 'e2e4 e7e5 g1f3 b8c6 f1c4',
        daysPerTurn: 3,
        wtime: const Duration(days: 3).inMilliseconds,
        btime: const Duration(days: 2, hours: 23).inMilliseconds,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    // Black to play: White premoves d2-d4.
    await playMove(tester, 'd2', 'd4');
    await tester.pump(const Duration(milliseconds: 100));
    await shoot(tester, '34-corres-premove-queued');
    api.gameLines.add(
      gameStateJson(
        moves: 'e2e4 e7e5 g1f3 b8c6 f1c4 g8f6',
        wtime: const Duration(days: 3).inMilliseconds,
        btime: const Duration(days: 3).inMilliseconds,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.posts.map((p) => p.$1), contains('/api/board/game/abcdefgh/move/d2d4'));
    // The move sent, as lichess's stream then says.
    api.gameLines.add(
      gameStateJson(
        moves: 'e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 d2d4',
        wtime: const Duration(days: 3).inMilliseconds,
        btime: const Duration(days: 3).inMilliseconds,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await shoot(tester, '35-corres-premove-played');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets("a book's last diagram", (tester) async {
    final diagram = _diagram(70, 2, 'r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQK2R');
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        PdfDiagramScreen(
          bookId: 'b1',
          bookTitle: 'Tactics Workbook',
          diagram: diagram,
          onShown: (_) {},
          // The time reading the book, from the page's clock below.
          readingTime: ValueNotifier(const Duration(minutes: 12, seconds: 34)),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(PdfDiagramScreen)));
    await tester.runAsync(
      () => container.read(bookLibraryProvider).saveDiagrams('b1', diagram.page, [diagram]),
    );
    await settleScreenshot(tester);
    await tester.tap(find.byKey(const ValueKey('book-last-diagram')));
    await shoot(tester, '32-pdf-diagram-marked');
  });

  testWidgets('all diagrams, the last one marked', (tester) async {
    final diagrams = [
      _diagram(44, 0, '6k1/5ppp/8/8/8/8/5PPP/R5K1'),
      _diagram(45, 0, 'r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQK2R'),
      _diagram(45, 1, '8/8/4k3/8/8/4K3/4P3/8'),
      _diagram(46, 0, 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR'),
      _diagram(47, 0, '2r3k1/5ppp/8/8/8/8/5PPP/3R2K1'),
    ].toIList();
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const PdfDiagramsScreen(bookId: 'b1'),
        overrides: {
          bookDiagramsProvider: bookDiagramsProvider.overrideWith((ref, id) => diagrams),
          bookLastDiagramProvider: bookLastDiagramProvider.overrideWith((ref, id) => '45:1'),
        },
      ),
    );
    await shoot(tester, '33-all-diagrams-marked');
  });
}
