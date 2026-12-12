import 'package:fake_async/fake_async.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/model/progression/streak.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_providers.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';
import '../puzzle/mock_server_responses.dart';

void main() {
  test("the puzzle noted for a day: yesterday's still shown gives way to the new one", () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    const yesterday = Day(2026, 11, 28);
    const today = Day(2026, 11, 29);
    Future<String?> noted(Day day) async =>
        (await db.query(
              'kv',
              where: 'key = ?',
              whereArgs: ['daily_puzzle:${day.key}'],
            )).firstOrNull?['value']
            as String?;

    await recordDailyPuzzle(db, yesterday, 'old01');
    // The app kept showing yesterday's puzzle today.
    await recordDailyPuzzle(db, today, 'old01');
    expect(await noted(today), 'old01');
    // Lichess's new one: it replaces the stale one.
    await recordDailyPuzzle(db, today, 'new02');
    expect(await noted(today), 'new02');
    // Once the day has its own puzzle, it's kept.
    await recordDailyPuzzle(db, today, 'other');
    expect(await noted(today), 'new02');
    expect(await noted(yesterday), 'old01');
  });

  test("a puzzle solved before the day began isn't the day's: not done, and replaced", () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    final now = DateTime.now();
    final today = Day.of(now);
    final todayStart = DateTime(now.year, now.month, now.day);
    // Yesterday's puzzle, solved yesterday (on lichess.org, say): nothing noted yesterday.
    await db.insert('xp_event', {
      'id': 'puzzle:old01',
      'userId': fakeAuthUser.user.id.value,
      'source': 'puzzle',
      'xp': 1,
      'createdAt': todayStart.subtract(const Duration(hours: 3)).millisecondsSinceEpoch,
    });
    // The app opens after midnight, before lichess's new puzzle: yesterday's is shown.
    await recordDailyPuzzle(db, today, 'old01');
    final counts = await readDailyCounts(db, fakeAuthUser.user.id, since: todayStart);
    expect(counts[today]?.puzzle ?? false, isFalse);

    // Lichess's new one replaces it.
    await recordDailyPuzzle(db, today, 'new02');
    final noted = await db.query('kv', where: 'key = ?', whereArgs: ['daily_puzzle:${today.key}']);
    expect(noted.single['value'], 'new02');
  });

  test("today's puzzle task follows the puzzle of the day shown, as its card does", () async {
    final container = await makeContainer(
      authUser: fakeAuthUser,
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(
            () => MockClient((request) async {
              if (request.url.path == '/api/puzzle/daily') {
                return http.Response(mockDailyPuzzleResponse, 200);
              }
              return http.Response('', 404);
            }),
          ),
        ),
      },
    );
    final db = await container.read(knightlyDatabaseProvider.future);
    final today = Day.of(DateTime.now());
    Future<void> solve(String id) => db.insert('xp_event', {
      'id': 'puzzle:$id',
      'userId': fakeAuthUser.user.id.value,
      'source': 'puzzle',
      'xp': 1,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
    // Another puzzle noted for today, and solved today (yesterday's, just after midnight).
    await db.insert('kv', {'key': 'daily_puzzle:${today.key}', 'value': 'old01'});
    await solve('old01');
    container.listen(dailyPuzzleProvider, (_, _) {});
    await container.read(dailyPuzzleProvider.future);
    container.listen(dailyTrainingProvider, (_, _) {});
    bool puzzleDone(IList<DailyTaskProgress>? tasks) =>
        tasks!.firstWhere((t) => t.task == DailyTask.puzzle).isDone;

    expect(puzzleDone(await container.read(dailyTrainingProvider.future)), isFalse);

    // The puzzle shown, solved.
    await solve('0XqV2');
    container.invalidate(dailyTrainingProvider);
    expect(puzzleDone(await container.read(dailyTrainingProvider.future)), isTrue);
  });

  test('a puzzle shows as solved only when it is the one solved', () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    await db.insert('xp_event', {
      'id': 'puzzle:old01',
      'userId': fakeAuthUser.user.id.value,
      'source': 'puzzle',
      'xp': 1,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
    container.listen(puzzleSolvedProvider(const PuzzleId('old01')), (_, _) {});
    container.listen(puzzleSolvedProvider(const PuzzleId('new02')), (_, _) {});

    expect(await container.read(puzzleSolvedProvider(const PuzzleId('old01')).future), isTrue);
    expect(await container.read(puzzleSolvedProvider(const PuzzleId('new02')).future), isFalse);
  });

  test('the puzzle of the day is checked again after an hour, while watched', () {
    fakeAsync((async) {
      var requests = 0;
      late ProviderContainer container;
      lichessClientContainer(
        MockClient((request) async {
          if (request.url.path != '/api/puzzle/daily') return http.Response('', 404);
          requests++;
          return http.Response(mockDailyPuzzleResponse, 200);
        }),
      ).then((c) => container = c);
      async.flushMicrotasks();
      final subscription = container.listen(dailyPuzzleProvider, (_, _) {});
      async.elapse(const Duration(seconds: 1));
      expect(requests, 1);
      expect(container.read(dailyPuzzleProvider).value?.puzzle.id.value, '0XqV2');

      async.elapse(const Duration(minutes: 59));
      expect(requests, 1);
      async.elapse(const Duration(minutes: 1, seconds: 1));
      expect(requests, 2);
      subscription.close();
      container.dispose();
      async.flushTimers();
    });
  });
}
