// Knightly: renders the weekly review's end, a correspondence premove and a book's last diagram at
// a phone's size, to compare with the design prototype. Not a test of behaviour: run it on its
// own, it writes PNGs to build/screenshots/. Then:
//
//   flutter test test/screenshots/other_screens_test.dart
//   python scripts/compare_screens.py 3
@Tags(['screenshots'])
library;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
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

import '../model/auth/fake_auth_storage.dart';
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
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(WeeklyReviewScreen.buildRoute()),
            child: const Text('Open'),
          ),
        ),
        // An empty week: no games from lichess.
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
          ),
        },
      ),
    );
    // Last week's focus, which this week's review keeps.
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      await db.insert('weekly_review', {
        'weekKey': '2000-01-01',
        'userId': fakeAuthUser.user.id.value,
        'focusTag': 'missed_tactic',
        'rule': 'Checks, captures, threats: every move',
        'doneAt': DateTime(2000).millisecondsSinceEpoch,
        'gamesReviewed': 1,
        'cardsDone': 0,
        'cardsRight': 0,
        'tagged': 0,
      });
    });
    await tester.tap(find.text('Open'));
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

  testWidgets('a correspondence premove, saved on the analysis board', (tester) async {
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

    // Black to play: on the analysis board, White plays 3...Nf6 4. d4 and saves it from the move
    // menu.
    await tester.tap(find.byKey(const ValueKey('correspondence-analysis')));
    await settleScreenshot(tester);
    // The game's board stays under the analysis screen: play on the one on top.
    final board = tester.getRect(find.byType(Chessboard).hitTestable().last);
    await playMove(tester, 'g8', 'f6', boardRect: board);
    await playMove(tester, 'd2', 'd4', boardRect: board);
    await settleScreenshot(tester);
    await tester.longPress(find.textContaining('d4').last);
    await settleScreenshot(tester);
    expect(find.byKey(const ValueKey('premove-action')), findsOneWidget);
    expect(find.text('Save as premove'), findsOneWidget);
    await shoot(tester, '36-corres-premove-menu');
    await tester.tap(find.text('Save as premove'));
    await settleScreenshot(tester);
    await tester.pageBack();
    await settleScreenshot(tester);
    // The game: the premove waiting, as the Analysis button's badge says.
    expect(find.text('1'), findsWidgets);
    await shoot(tester, '34-corres-premove-queued');

    // Black plays 3...Nf6: the premove goes at once.
    api.gameLines.add(
      gameStateJson(
        moves: 'e2e4 e7e5 g1f3 b8c6 f1c4 g8f6',
        wtime: const Duration(days: 3).inMilliseconds,
        btime: const Duration(days: 3).inMilliseconds,
      ),
    );
    await settleScreenshot(tester);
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
    expect(find.text('4. d4 played from your premove.'), findsOneWidget);
    await shoot(tester, '35-corres-premove-played', settle: false);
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
