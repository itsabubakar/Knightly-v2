// Knightly: renders the tagging screens (the analysis board of your own game and its menu, a
// pattern, the moves to tag and a pattern's cases on the board) at a phone's size, to compare with the design prototype. Not a test of behaviour: run
// it on its own, it writes PNGs to build/screenshots/. Then:
//
//   flutter test test/screenshots/tagging_screens_test.dart
//   python scripts/compare_screens.py 4
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/auto_tag_run.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/auto_tag_run_screen.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/pattern_screen.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/view/review/tagging_settings_screen.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
import 'package:material_ui/material_ui.dart';

import '../network/fake_http_client_factory.dart';
import '../test_helpers.dart';
import '../view/engine/test_engine_app.dart' show gameResponses;
import 'screenshot_helpers.dart';

const _gameId = GameId('qVChCOTc');

/// A game of the user's (Black), finished.
final _myGame = gameResponses[_gameId]!
    .replaceFirst(
      '"name":"veloce","patron":true,"id":"veloce"',
      '"name":"testUser","id":"testuser"',
    )
    .replaceFirst('"status":"mate",', '"status":"mate","source":"lobby",');

/// A game an Auto-tag games run can tag.
AutoTagCandidate _candidate(
  String id,
  String opponent,
  Perf perf,
  GameResult result,
  bool analysed,
) => (
  id: GameId(id),
  opponent: opponent,
  perf: perf,
  result: result,
  playedAt: DateTime(2026, 12, 20),
  side: Side.white,
  analysed: analysed,
  tagged: false,
  lastFen: 'r1b2rk1/pp3ppp/2n1p3/q2pP3/3P4/P1PB1N2/2Q2PPP/R4RK1 w - - 1 15',
);

final _candidates = [
  _candidate('game0001', 'ChessWiz9', Perf.blitz, GameResult.loss, false),
  _candidate('game0002', 'Lena_K', Perf.rapid, GameResult.loss, true),
  _candidate('game0003', 'Tomas_R', Perf.blitz, GameResult.win, true),
  _candidate('game0004', 'PawnStorm', Perf.blitz, GameResult.win, false),
  _candidate('game0005', 'Atteubis', Perf.rapid, GameResult.loss, true),
  _candidate('game0006', 'BorisStopar', Perf.blitz, GameResult.draw, false),
  for (var i = 7; i <= 14; i++)
    _candidate(
      'game00${i.toString().padLeft(2, '0')}',
      'Opponent$i',
      Perf.blitz,
      GameResult.win,
      i.isEven,
    ),
].toIList();

/// An Auto-tag games run, as it is.
class _FixedRun(final AutoTagRunState fixed) extends AutoTagRunNotifier {
  @override
  AutoTagRunState? build() => fixed;
}

/// The run of [_candidates] with the first [done] games tagged.
AutoTagRunState _run(int done, {AutoTagRunStatus status = AutoTagRunStatus.running}) {
  const found = [
    (['missed_tactic', 'time_trouble'], <String>[], <String?>['fork', null]),
    (['hanging_piece'], ['positional_error'], <String?>[null]),
    (<String>[], <String>[], <String?>[]),
    (['missed_tactic', 'opening_mistake'], <String>[], <String?>['pin', null]),
  ];
  return AutoTagRunState(
    games: [
      for (final (i, game) in _candidates.indexed)
        if (i < done)
          AutoTagRunGame(
            game: game,
            done: true,
            added: found[i % found.length].$1.toIList(),
            themes: found[i % found.length].$3.toIList(),
            yours: found[i % found.length].$2.toIList(),
            firstPly: 20,
          )
        else
          AutoTagRunGame(game: game),
    ].toIList(),
    status: status,
    current: done,
    analysing: status == AutoTagRunStatus.running ? (evaluated: 24, moves: 41) : null,
  );
}

/// A game reviewed on [day] of December, its [tags] by the number of moves.
ReviewedGame _game(String id, int day, Map<int, String> tags) => (
  info: (
    gameId: GameId(id),
    opponent: 'PawnStorm',
    playedAt: DateTime(2026, 12, day),
    orientation: Side.white,
    plies: 80,
  ),
  tags: [for (final MapEntry(:key, :value) in tags.entries) (ply: key, san: 'g5', tagId: value)]
      .toIList(),
  verdicts: const ISetConst({}),
);

void main() {
  setUpAll(loadScreenshotFonts);

  void mockWakelock(WidgetTester tester) =>
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
      );

  testWidgets('your game on the analysis board, and its menu', (tester) async {
    mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const AnalysisScreen(
          options: AnalysisOptions.archivedGame(orientation: Side.black, gameId: _gameId),
        ),
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(
              () => MockClient(
                (request) => request.url.path == '/game/export/$_gameId'
                    ? mockResponse(_myGame, 200)
                    : mockResponse('', 404),
              ),
            ),
          ),
        },
      ),
    );
    await shoot(tester, '40-analysis-own-game');
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await shoot(tester, '41-analysis-menu');
  });

  testWidgets('a pattern: cases, games, how they ended', (tester) async {
    final range = lastDays(7, DateTime(2026, 12, 25, 12));
    final games = [
      _game('game0001', 24, {44: 'hanging_piece', 54: 'hanging_piece', 62: 'hanging_piece'}),
      _game('game0002', 23, {30: 'hanging_piece', 41: 'hanging_piece'}),
      _game('game0003', 22, {22: 'hanging_piece'}),
      _game('game0004', 21, {50: 'hanging_piece'}),
      _game('game0005', 20, {12: 'opening_mistake'}),
    ];
    final data = computeInsights(
      range: range,
      games: games,
      results: {
        'game0001': (result: GameResult.loss, finishedAt: DateTime(2026, 12, 24)),
        'game0002': (result: GameResult.loss, finishedAt: DateTime(2026, 12, 23)),
        'game0003': (result: GameResult.win, finishedAt: DateTime(2026, 12, 22)),
        'game0004': (result: GameResult.draw, finishedAt: DateTime(2026, 12, 21)),
        'game0005': (result: GameResult.win, finishedAt: DateTime(2026, 12, 20)),
      },
      notedPlies: const {},
      kindOf: (id) => kStarterTags.where((tag) => tag.id == id).firstOrNull?.kind,
      labelOf: (id) => kStarterTags.where((tag) => tag.id == id).firstOrNull?.label ?? id,
    );
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        PatternScreen('hanging_piece', range: range),
        overrides: {insightsProvider: insightsProvider.overrideWith((ref, _) => data)},
      ),
    );
    await shoot(tester, '42-pattern');
  });

  /// The board of the user's game going through [queue], opened from a button.
  Future<void> openQueue(WidgetTester tester, TagQueue queue) async {
    mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => openTagQueue(context, queue),
              child: const Text('open'),
            ),
          ),
        ),
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(
              () => MockClient(
                (request) => request.url.path == '/game/export/$_gameId'
                    ? mockResponse(_myGame, 200)
                    : mockResponse('', 404),
              ),
            ),
          ),
        },
      ),
    );
    await tester.tap(find.text('open'));
    await settleScreenshot(tester);
  }

  TagQueueItem item(GameId gameId, int ply, String san, String opponent) => TagQueueItem(
    gameId: gameId,
    ply: ply,
    san: san,
    orientation: Side.black,
    opponent: opponent,
    cardId: 'mistake:${gameId.value}:${ply - 1}',
  );

  testWidgets('the moves to tag, on the board', (tester) async {
    await openQueue(
      tester,
      TagQueue(
        kind: TagQueueKind.toTag,
        label: 'To tag',
        items: [
          item(_gameId, 12, 'Nc6', 'Stockfish'),
          item(_gameId, 20, 'Nb4', 'Stockfish'),
          for (var i = 0; i < 21; i++) item(GameId('other${i ~/ 4}00'), 8 + i, 'd6', 'PawnStorm'),
        ].toIList(),
      ),
    );
    await shoot(tester, '43-to-tag-at-move');
    await tester.tap(find.byKey(const ValueKey('goto-next')));
    await shoot(tester, '44-to-tag-look-around');
    await tester.tap(find.byKey(const ValueKey('tag-queue-action')));
    await settleScreenshot(tester);
    await tester.tap(find.byKey(const ValueKey('tag-move')));
    await tester.pumpAndSettle();
    await shoot(tester, '45-to-tag-sheet');
    await tester.tap(find.byKey(const ValueKey('move-tag-missed_tactic')));
    await settleScreenshot(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('review-sheet-done')));
    await tester.tap(find.byKey(const ValueKey('review-sheet-done')));
    await settleScreenshot(tester);
    await shoot(tester, '46-to-tag-next-move');
    for (final messenger in tester.stateList<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger),
    )) {
      messenger.removeCurrentSnackBar();
    }
    await tester.pumpAndSettle();
    tester.widget<BottomBarButton>(find.byKey(const ValueKey('tag-move'))).onTap!();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('move-tag-hanging_piece')));
    await settleScreenshot(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('review-sheet-done')));
    await tester.tap(find.byKey(const ValueKey('review-sheet-done')));
    await settleScreenshot(tester);
    for (final messenger in tester.stateList<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger),
    )) {
      messenger.removeCurrentSnackBar();
    }
    await tester.pumpAndSettle();
    await shoot(tester, '47-to-tag-next-game');
  });

  testWidgets("a pattern's cases, on the board", (tester) async {
    await openQueue(
      tester,
      TagQueue(
        kind: TagQueueKind.cases,
        label: 'Hanging piece',
        items: [
          item(_gameId, 20, 'Nb4', 'Stockfish'),
          for (var i = 0; i < 18; i++) item(GameId('other${i ~/ 3}00'), 8 + i, 'd6', 'PawnStorm'),
        ].toIList(),
      ),
    );
    await shoot(tester, '48-case-on-board');
  });

  testWidgets('the last case', (tester) async {
    await openQueue(
      tester,
      TagQueue(
        kind: TagQueueKind.cases,
        label: 'Hanging piece',
        items: [
          for (var i = 0; i < 18; i++) item(GameId('other${i ~/ 3}00'), 8 + i, 'd6', 'PawnStorm'),
          item(_gameId, 20, 'Nb4', 'Stockfish'),
        ].toIList(),
        index: 18,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('tag-queue-action')));
    await shoot(tester, '49-last-case');
  });

  group('Auto-tag games', () {
    final untagged = untaggedGamesProvider.overrideWith((ref) => _candidates);
    final candidates = autoTagCandidatesProvider.overrideWith((ref, range) => _candidates);

    testWidgets('the Insights card, the range sheet', (tester) async {
      await tester.pumpWidget(
        await screenshotApp(
          tester,
          const InsightsScreen(),
          overrides: {untaggedGamesProvider: untagged, autoTagCandidatesProvider: candidates},
        ),
      );
      await shoot(tester, '50-insights-untagged');
      await tester.tap(find.byKey(const ValueKey('insights-auto-tag')));
      await tester.pumpAndSettle();
      await shoot(tester, '51-auto-tag-range');
      await tester.tap(find.byKey(const ValueKey('auto-tag-pick-dates')));
      await tester.pumpAndSettle();
      await shoot(tester, '52-auto-tag-dates');
    });

    testWidgets('the run', (tester) async {
      await tester.pumpWidget(
        await screenshotApp(
          tester,
          const AutoTagRunScreen(),
          overrides: {
            autoTagRunProvider: autoTagRunProvider.overrideWith(() => _FixedRun(_run(4))),
          },
        ),
      );
      await shoot(tester, '53-auto-tag-run');
    });

    for (final (name, run) in [
      ('54-floating-bar', _run(8)),
      ('56-floating-bar-done', _run(14, status: AutoTagRunStatus.done)),
    ]) {
      testWidgets('the floating bar: $name', (tester) async {
        await tester.pumpWidget(
          await screenshotApp(
            tester,
            const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(padding: EdgeInsets.all(8.0), child: AutoTagFloatingBar()),
              ),
            ),
            overrides: {autoTagRunProvider: autoTagRunProvider.overrideWith(() => _FixedRun(run))},
          ),
        );
        await shoot(tester, name);
      });
    }

    testWidgets('done', (tester) async {
      await tester.pumpWidget(
        await screenshotApp(
          tester,
          const AutoTagRunScreen(),
          overrides: {
            autoTagRunProvider: autoTagRunProvider.overrideWith(
              () => _FixedRun(_run(14, status: AutoTagRunStatus.done)),
            ),
          },
        ),
      );
      await shoot(tester, '55-auto-tag-done');
    });

    testWidgets('Tagging and insights', (tester) async {
      await tester.pumpWidget(
        await screenshotApp(
          tester,
          const TaggingSettingsScreen(),
          overrides: {untaggedGamesProvider: untagged, autoTagCandidatesProvider: candidates},
        ),
      );
      await shoot(tester, '57-tagging-settings');
    });
  });
}
