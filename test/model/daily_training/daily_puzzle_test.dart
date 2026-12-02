import 'package:fake_async/fake_async.dart';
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
