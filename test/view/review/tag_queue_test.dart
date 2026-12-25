import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../network/fake_http_client_factory.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';
import '../engine/test_engine_app.dart' show gameResponses;

const _gameId = GameId('qVChCOTc');

/// A game of the user's (Black), finished.
final _myGame = gameResponses[_gameId]!
    .replaceFirst(
      '"name":"veloce","patron":true,"id":"veloce"',
      '"name":"testUser","id":"testuser"',
    )
    .replaceFirst('"status":"mate",', '"status":"mate","source":"lobby",');

TagQueueItem _item(GameId gameId, int ply, String san, String opponent) => TagQueueItem(
  gameId: gameId,
  ply: ply,
  san: san,
  orientation: Side.black,
  opponent: opponent,
  cardId: 'mistake:${gameId.value}:${ply - 1}',
);

/// Lets the database work (real time) run between the frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

String _strip(WidgetTester tester) => tester
    .widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('tag-queue-strip')),
            matching: find.byType(Text),
          )
          .first,
    )
    .data!;

void main() {
  testWidgets("the moves to tag, one after the other on the game's board", (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
    );
    final queue = TagQueue(
      kind: TagQueueKind.toTag,
      label: 'To tag',
      items: [
        _item(_gameId, 12, 'Nc6', 'Stockfish'),
        _item(_gameId, 20, 'Nb4', 'Stockfish'),
        _item(const GameId('other001'), 8, 'd6', 'MarcoP'),
      ].toIList(),
    );
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: Builder(
        builder: (context) =>
            TextButton(onPressed: () => openTagQueue(context, queue), child: const Text('open')),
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
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await _settle(tester);

    // At the first move to tag.
    expect(_strip(tester), 'To tag · 1 of 3 · vs Stockfish · 6…Nc6');

    // Looking around the game: back to the move.
    await tester.tap(find.byKey(const ValueKey('goto-next')));
    await tester.pump();
    expect(_strip(tester), "To tag · 1 of 3 · you're at 7. Ba3");
    await tester.tap(find.byKey(const ValueKey('tag-queue-action')));
    await tester.pump();
    expect(_strip(tester), 'To tag · 1 of 3 · vs Stockfish · 6…Nc6');

    // Tag tags the queue's move, wherever the board is; Save · next goes to the next one.
    await tester.tap(find.byKey(const ValueKey('goto-next')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tag-move')));
    await _settle(tester);
    expect(find.text('Save · next'), findsOne);
    expect(find.text('Not a mistake'), findsOne);
    await tester.tap(find.byKey(const ValueKey('move-tag-missed_tactic')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('review-sheet-done')));
    await tester.tap(find.byKey(const ValueKey('review-sheet-done')));
    await _settle(tester);
    expect(_strip(tester), 'To tag · 2 of 3 · vs Stockfish · 10…Nb4');

    // Not a mistake: the game's moves are done, the panel offers the next game.
    // (Under the snackbar telling the tag.)
    tester.widget<BottomBarButton>(find.byKey(const ValueKey('tag-move'))).onTap!();
    await _settle(tester);
    tester
        .widget<OutlinedButton>(find.byKey(const ValueKey('review-sheet-not-mistake')))
        .onPressed!();
    await _settle(tester);
    expect(find.byKey(const ValueKey('tag-queue-panel')), findsOne);
    expect(find.text('vs Stockfish, done · 1 tagged'), findsOne);
    expect(find.text('1 left in 1 game'), findsOne);
    expect(find.text('Next game · vs MarcoP, 1 to tag'), findsOne);

    // Staying on the game: a link to the next game.
    await tester.tap(find.byKey(const ValueKey('tag-queue-stay')));
    await tester.pump();
    expect(find.text('Next game ›'), findsOne);

    // The snackbars' timers.
    await tester.pump(const Duration(seconds: 5));
  });
}
