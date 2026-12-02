import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_start.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../../test_helpers.dart';

const _gameId = GameId('abcd1234');

void main() {
  test('the day of a correspondence game: the day it started is day 1', () {
    final start = DateTime(2026, 11, 10, 23, 30);
    expect(correspondenceDay(start, DateTime(2026, 11, 10, 23, 45)), 1);
    expect(correspondenceDay(start, DateTime(2026, 11, 11, 0, 5)), 2);
    expect(correspondenceDay(start, DateTime(2026, 12, 2, 9)), 23);
  });

  test('how long a game lasted', () {
    final start = DateTime(2026, 10, 1, 12);
    expect(gameLasted(start, DateTime(2026, 10, 1, 18)), 'lasted 1 day');
    expect(gameLasted(start, DateTime(2026, 11, 11, 12)), 'lasted 41 days');
  });

  test('asks lichess once per game, then keeps the start on the phone', () async {
    var requests = 0;
    final container = await makeContainer(
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(
            () => MockClient((request) {
              if (request.url.path == '/game/export/$_gameId') {
                requests++;
                return mockResponse('{"id":"abcd1234","createdAt":1762776000000}', 200);
              }
              return mockResponse('', 404);
            }),
          ),
        ),
      },
    );
    ProviderSubscription<AsyncValue<DateTime?>> keepAlive() =>
        container.listen(gameStartProvider(_gameId), (_, _) {});

    final first = keepAlive();
    expect(
      await container.read(gameStartProvider(_gameId).future),
      DateTime.fromMillisecondsSinceEpoch(1762776000000),
    );
    first.close();
    container.invalidate(gameStartProvider(_gameId));

    keepAlive();
    expect(
      await container.read(gameStartProvider(_gameId).future),
      DateTime.fromMillisecondsSinceEpoch(1762776000000),
    );
    expect(requests, 1);
  });

  test("unknown when lichess doesn't have it", () async {
    final container = await makeContainer(
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
        ),
      },
    );
    container.listen(gameStartProvider(_gameId), (_, _) {});
    expect(await container.read(gameStartProvider(_gameId).future), isNull);
  });
}
