// Knightly: renders the end of a game and its one Analyse: the result sheet, then the analysis
// board it opens, the computer analysis started (auto-tag on), then the game tagged. Not a test of
// behaviour: run it on its own, it writes PNGs to build/screenshots/. Then:
//
//   flutter test test/screenshots/game_end_analyse_test.dart
//   python scripts/compare_screens.py
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/board_api/board_api.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/board_game/game_result_sheet.dart';
import 'package:lichess_mobile/src/view/game/game_screen.dart';
import 'package:lichess_mobile/src/view/game/game_screen_providers.dart';
import 'package:material_ui/material_ui.dart';

import '../model/board_api/fake_board_api.dart';
import '../network/fake_http_client_factory.dart';
import 'screenshot_helpers.dart';

/// A game the user (White) lost: castled into Bxh2+, resigned after Ng4.
const _san =
    'e4 e5 Nf3 Nc6 Bc4 Nf6 Ng5 d5 exd5 Na5 Bb5+ c6 dxc6 bxc6 Be2 h6 Nf3 e4 Ne5 Bd6 d4 exd3 '
    'Nxd3 Qc7 Nc3 O-O O-O Bxh2+ Kh1 Ng4';

/// [_san] in UCI, as the Board API streams it.
String _uci() {
  Position position = Chess.initial;
  final moves = <String>[];
  for (final san in _san.split(' ')) {
    final move = position.parseSan(san) ?? (throw StateError(san));
    moves.add(move.uci);
    position = position.play(move);
  }
  return moves.join(' ');
}

/// The tags Knightly puts on the game once analysed: ply, SAN, tag, theme, reason.
const _tags = [
  (11, 'Bb5+', 'opening_mistake', null, 'Move 6, in the opening'),
  (27, 'O-O', 'missed_tactic', null, 'O-O fails to Bxh2+'),
];

void main() {
  setUpAll(loadScreenshotFonts);

  /// Plays the game to its end, the user letting Knightly tag their games: the result sheet shows.
  Future<(ProviderContainer, FakeBoardApi)> endGame(
    WidgetTester tester, {
    ShowRatings showRatings = ShowRatings.yes,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
    );
    final api = FakeBoardApi();
    api.getResponses['/game/export/abcdefgh'] = {
      'id': 'abcdefgh',
      'rated': true,
      'source': 'lobby',
      'variant': 'standard',
      'speed': 'rapid',
      'perf': 'rapid',
      'createdAt': 1766620800000,
      'lastMoveAt': 1766621400000,
      'status': 'resign',
      'winner': 'black',
      'players': {
        'white': {
          'user': {'name': 'testUser', 'id': 'testuser'},
          'rating': 1500,
          'ratingDiff': -6,
        },
        'black': {
          'user': {'name': 'opponent', 'id': 'opponent'},
          'rating': 1550,
          'ratingDiff': 5,
        },
      },
      'moves': _san,
      'clock': {'initial': 600, 'increment': 5, 'totalTime': 800},
    };
    final moves = _uci();
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const GameScreen(source: ExistingGameSource(GameFullId('abcdefghwxyz'))),
        overrides: {
          useBoardApiProvider: useBoardApiProvider.overrideWithValue(true),
          showRatingsPrefProvider: showRatingsPrefProvider.overrideWith((ref) => showRatings),
          kidModeProvider: kidModeProvider.overrideWith((ref) => false),
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(api.client),
          ),
        },
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(GameScreen)));
    // Knightly tags the user's games.
    await tester.runAsync(
      () => container.read(autoTagSettingsProvider.notifier).setMode(TagMode.automatically),
    );
    api.gameLines.add(gameFullJson(moves: moves.split(' ').take(30).join(' ')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    api.gameLines.add(gameStateJson(moves: moves, status: 'resign', winner: 'black'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    return (container, api);
  }

  /// Ends the screen's timers.
  Future<void> close(WidgetTester tester, FakeBoardApi api) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 10; i++) {
      await settleScreenshot(tester);
      await tester.pump(const Duration(seconds: 1));
    }
    api.close();
  }

  testWidgets('the end of a game: one Analyse, which analyses and tags', (tester) async {
    final (container, api) = await endGame(tester);
    await shoot(tester, '85-game-end-sheet');

    // The one Analyse: the board opens, the computer analysis starts.
    final analyse = find.descendant(
      of: find.byType(BoardGameResultSheet),
      matching: find.widgetWithText(OutlinedButton, 'Analyse'),
    );
    await tester.ensureVisible(analyse);
    await tester.tap(analyse);
    await settleScreenshot(tester);
    await tester.pump(const Duration(milliseconds: 500));
    // Analysing (no Auto-tag on the board: the analysis tags the game).
    expect(
      container.read(serverAnalysisServiceProvider).currentAnalysis.value,
      const ServerAnalysisSource.game(gameId: GameId('abcdefgh')),
    );
    expect(find.byKey(const ValueKey('auto-tag-bar')), findsNothing);
    await shoot(tester, '86-game-end-board-analysing', settle: false);

    // Once analysed, Knightly's tags (put here directly: no engine in tests).
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      for (final (ply, san, tag, theme, reason) in _tags) {
        await db.insert('move_tag', {
          'gameId': 'abcdefgh',
          'userId': 'testuser',
          'ply': ply,
          'san': san,
          'tag': tag,
          'createdAt': 0,
          'auto': 1,
          'theme': theme,
          'reason': reason,
        });
      }
      await db.insert('auto_tag_scan', {
        'gameId': 'abcdefgh',
        'userId': 'testuser',
        'taggedAt': 0,
        'found': _tags.length,
      });
    });
    container.invalidate(gameReviewProvider(const GameId('abcdefgh')));
    container.invalidate(isGameAutoTaggedProvider(const GameId('abcdefgh')));
    await settleScreenshot(tester);
    expect(find.byType(AnalysisScreen), findsOneWidget);
    await shoot(tester, '87-game-end-board-tagged');

    await close(tester, api);
  });

  testWidgets('the end of a game, ratings hidden', (tester) async {
    final (_, api) = await endGame(tester, showRatings: ShowRatings.no);
    await shoot(tester, '88-game-end-sheet-no-ratings');
    await close(tester, api);
  });
}
