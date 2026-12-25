// Knightly: renders a tagged game's moves (the tags as notes after the moves) and the Auto-tag
// button (tagging, then tagged) at a phone's size, to review. Not a test of behaviour: run it on its
// own, it writes PNGs to build/screenshots/. Then:
//
//   flutter test test/screenshots/tag_notes_test.dart
//   python scripts/compare_screens.py
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../network/fake_http_client_factory.dart';
import '../test_helpers.dart';
import '../view/engine/test_engine_app.dart' show gameResponses;
import 'screenshot_helpers.dart';

const _gameId = GameId('qVChCOTc');

const _options = AnalysisOptions.archivedGame(orientation: Side.black, gameId: _gameId);

/// A game of the user's (Black), finished.
final _myGame = gameResponses[_gameId]!
    .replaceFirst(
      '"name":"veloce","patron":true,"id":"veloce"',
      '"name":"testUser","id":"testuser"',
    )
    .replaceFirst('"status":"mate",', '"status":"mate","source":"lobby",');

/// The tags on the user's moves: Knightly's (with a theme and a reason) and one of the user's.
const _tags = [
  (
    ply: 4,
    san: 'Nf6',
    tag: 'opening_mistake',
    auto: 1,
    theme: null,
    reason: 'Move 2, in the opening',
  ),
  (ply: 12, san: 'Nc6', tag: 'missed_tactic', auto: 1, theme: 'fork', reason: 'Nc6 fails to Qxc6'),
  (
    ply: 12,
    san: 'Nc6',
    tag: 'time_trouble',
    auto: 1,
    theme: null,
    reason: '1:17 left on the clock',
  ),
  (ply: 20, san: 'Nb4', tag: 'hanging_piece', auto: 0, theme: null, reason: null),
];

void main() {
  setUpAll(loadScreenshotFonts);

  /// Opens the user's game with [_tags] on its moves, on the move after the tagged Nc6.
  Future<ProviderContainer> openTaggedGame(WidgetTester tester, {bool tagged = false}) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
    );
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const AnalysisScreen(options: _options),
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
    await settleScreenshot(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      for (final tag in _tags) {
        await db.insert('move_tag', {
          'gameId': _gameId.value,
          'userId': 'testuser',
          'ply': tag.ply,
          'san': tag.san,
          'tag': tag.tag,
          'createdAt': 0,
          'auto': tag.auto,
          'theme': tag.theme,
          'reason': tag.reason,
        });
      }
      if (tagged) {
        await db.insert('auto_tag_scan', {
          'gameId': _gameId.value,
          'userId': 'testuser',
          'taggedAt': 0,
          'found': 3,
        });
      }
    });
    container.invalidate(gameReviewProvider(_gameId));
    container.invalidate(isGameAutoTaggedProvider(_gameId));
    container.read(analysisControllerProvider(_options).notifier).jumpToNthNodeOnMainline(13);
    await settleScreenshot(tester);
    return container;
  }

  testWidgets('the tags as notes in the moves', (tester) async {
    final container = await openTaggedGame(tester, tagged: true);
    // Not reviewed yet: the engine hidden, so are Knightly's reasons. The button is off: tagged.
    await shoot(tester, '80-tag-notes-unreviewed');

    final prefs = container.read(analysisPreferencesProvider.notifier);
    if (container.read(analysisPreferencesProvider).hideEngineUntilReviewed) {
      await tester.runAsync(prefs.toggleHideEngineUntilReviewed);
    }
    await shoot(tester, '81-tag-notes-reasons');

    await tester.runAsync(prefs.toggleInlineNotation);
    await shoot(tester, '82-tag-notes-inline');
  });

  testWidgets('Auto-tag: tagging the game', (tester) async {
    await openTaggedGame(tester);
    await shoot(tester, '83-auto-tag-before');
    await tester.tap(find.byKey(const ValueKey('auto-tag-bar')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await shoot(tester, '84-auto-tag-tagging', settle: false);
    // The run and its messages end.
    for (var i = 0; i < 10; i++) {
      await settleScreenshot(tester);
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
