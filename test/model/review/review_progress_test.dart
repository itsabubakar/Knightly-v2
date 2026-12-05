import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/review_progress.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../../test_helpers.dart';
import '../auth/fake_auth_storage.dart';

const _gameId = GameId('abcd1234');

Future<ProviderContainer> _container({bool signedIn = true}) async {
  final container = await makeContainer(
    authUser: signedIn ? fakeAuthUser : null,
    overrides: {
      httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
        (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
      ),
    },
  );
  // Kept alive like the analysis bottom bar does by watching it.
  container.listen(reviewProgressProvider(_gameId), (_, _) {});
  return container;
}

void main() {
  test('unlocks at the last move, keeping the furthest move reached', () async {
    final container = await _container();
    final progress = container.read(reviewProgressProvider(_gameId).notifier);
    expect(
      await container.read(reviewProgressProvider(_gameId).future),
      const ReviewProgress(furthestPly: 0, unlocked: false),
    );

    expect(await progress.reached(20, 62), isFalse);
    // Going back doesn't lose the way.
    expect(await progress.reached(12, 62), isFalse);
    final halfway = container.read(reviewProgressProvider(_gameId)).value!;
    expect(halfway, const ReviewProgress(furthestPly: 20, unlocked: false));
    expect(halfway.fraction(62), closeTo(20 / 62, 0.001));

    expect(await progress.reached(62, 62), isTrue);
    expect(container.read(reviewProgressProvider(_gameId)).value!.unlocked, isTrue);
    // Unlocked once only.
    expect(await progress.reached(62, 62), isFalse);

    // Saved: the game stays unlocked when opened again.
    container.invalidate(reviewProgressProvider(_gameId));
    expect((await container.read(reviewProgressProvider(_gameId).future)).unlocked, isTrue);
  });

  test('the last move makes the game reviewed: XP once, even after Show anyway', () async {
    final container = await _container();
    await container.read(progressionProvider.future);
    final progress = container.read(reviewProgressProvider(_gameId).notifier);
    await progress.reached(20, 62);
    await progress.unlock();
    // Unlocked early: not reviewed yet.
    expect(container.read(progressionProvider).value!.totalXp, 0);

    // The arrow was already unlocked, so nothing to unlock, but the game is reviewed.
    expect(await progress.reached(62, 62), isFalse);
    expect(container.read(progressionProvider).value!.totalXp, kGameReviewedXp);

    // Once: reaching the end again earns nothing.
    container.invalidate(reviewProgressProvider(_gameId));
    await container.read(reviewProgressProvider(_gameId).future);
    await container.read(reviewProgressProvider(_gameId).notifier).reached(62, 62);
    expect(container.read(progressionProvider).value!.totalXp, kGameReviewedXp);
  });

  test('Show anyway unlocks before the end', () async {
    final container = await _container();
    final progress = container.read(reviewProgressProvider(_gameId).notifier);
    await progress.reached(8, 62);
    await progress.unlock();

    container.invalidate(reviewProgressProvider(_gameId));
    expect(
      await container.read(reviewProgressProvider(_gameId).future),
      const ReviewProgress(furthestPly: 8, unlocked: true),
    );
  });

  test('a game reviewed before the lock came is unlocked', () async {
    final container = await _container();
    await container.read(progressionProvider.future);
    container.listen(gameReviewProvider(_gameId), (_, _) {});
    await container.read(gameReviewProvider(_gameId).future);
    await container
        .read(gameReviewProvider(_gameId).notifier)
        .toggleTag(
          ply: 27,
          san: 'Nxe5',
          tagId: 'hanging_piece',
          info: (
            gameId: _gameId,
            opponent: 'Bob',
            playedAt: DateTime(2026, 11, 15),
            orientation: Side.white,
            plies: null,
          ),
        );

    container.invalidate(reviewProgressProvider(_gameId));
    expect((await container.read(reviewProgressProvider(_gameId).future)).unlocked, isTrue);
  });

  test('no lock when signed out', () async {
    final container = await _container(signedIn: false);
    expect((await container.read(reviewProgressProvider(_gameId).future)).unlocked, isTrue);
  });
}
