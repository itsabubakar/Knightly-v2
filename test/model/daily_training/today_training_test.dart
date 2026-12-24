import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/progression/streak.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

void main() {
  final userId = fakeAuthUser.user.id;

  test("today's training: what Knightly recorded, and what lichess has that it hasn't", () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    final now = DateTime.now();
    // A game and the puzzle of the day; one task keeps the streak.
    const goals = DailyGoals(review: false, study: false);

    var today = await readTodayTraining(db, userId, goals, now: now);
    expect(today.trainingDone, isFalse);
    expect(today.todayCounts, isFalse);

    // A game played on lichess.org, not synced yet: the streak counts, the puzzle is still to do.
    today = await readTodayTraining(db, userId, goals, now: now, lichessGameIds: {'game0001'});
    expect(today.trainingDone, isFalse);
    expect(today.todayCounts, isTrue);

    // Another puzzle solved isn't the puzzle of the day.
    await recordDailyPuzzle(db, Day.of(now), 'daily01');
    today = await readTodayTraining(
      db,
      userId,
      goals,
      now: now,
      lichessGameIds: {'game0001'},
      lichessSolvedPuzzles: {'other01'},
    );
    expect(today.trainingDone, isFalse);

    // The puzzle of the day solved too: done.
    today = await readTodayTraining(
      db,
      userId,
      goals,
      now: now,
      lichessGameIds: {'game0001'},
      lichessSolvedPuzzles: {'daily01'},
    );
    expect(today.trainingDone, isTrue);
  });

  test('a game Knightly already recorded counts once, synced or not', () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    final now = DateTime.now();
    const goals = DailyGoals(puzzle: false, review: false, study: false, games: 2);
    await db.insert('game_record', {
      'id': 'game0001',
      'userId': userId.value,
      'speed': 'rapid',
      'result': 'win',
      'finishedAt': now.millisecondsSinceEpoch,
    });

    var today = await readTodayTraining(db, userId, goals, now: now, lichessGameIds: {'game0001'});
    expect(today.trainingDone, isFalse);
    today = await readTodayTraining(
      db,
      userId,
      goals,
      now: now,
      lichessGameIds: {'game0001', 'game0002'},
    );
    expect(today.trainingDone, isTrue);
  });
}
