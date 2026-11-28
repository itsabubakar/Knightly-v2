import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

void main() {
  test("today's training counts today's games, reviews and study time (not analysis)", () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    container.listen(dailyTrainingProvider, (_, _) {});
    final db = await container.read(knightlyDatabaseProvider.future);
    final userId = fakeAuthUser.user.id.value;
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));

    // Nothing yet.
    var tasks = (await container.read(dailyTrainingProvider.future))!;
    expect(tasks.map((t) => t.isDone), [false, false, false, false]);

    await db.insert('game_record', {
      'id': 'today000',
      'userId': userId,
      'speed': 'rapid',
      'result': 'win',
      'finishedAt': now.millisecondsSinceEpoch,
    });
    // Yesterday's game doesn't count.
    await db.insert('game_record', {
      'id': 'yester00',
      'userId': userId,
      'speed': 'rapid',
      'result': 'win',
      'finishedAt': yesterday.millisecondsSinceEpoch,
    });
    await db.insert('xp_event', {
      'id': 'tag:abc:12:pin',
      'userId': userId,
      'source': 'tag',
      'xp': 1,
      'createdAt': now.millisecondsSinceEpoch,
    });
    await db.insert('study_session', {
      'userId': userId,
      'category': 'openings',
      'mode': 'stopwatch',
      'startedAt': now.millisecondsSinceEpoch,
      'durationSeconds': 12 * 60,
    });
    // The analysis board's time counts apart, not as study.
    await db.insert('study_session', {
      'userId': userId,
      'category': 'analysis',
      'mode': 'stopwatch',
      'startedAt': now.millisecondsSinceEpoch,
      'durationSeconds': 30 * 60,
    });
    container.invalidate(dailyTrainingProvider);
    tasks = (await container.read(dailyTrainingProvider.future))!;
    final byTask = {for (final t in tasks) t.task: t};
    expect(byTask[DailyTask.play]!.done, 1);
    expect(byTask[DailyTask.play]!.isDone, isTrue);
    expect(byTask[DailyTask.review]!.isDone, isTrue);
    expect(byTask[DailyTask.study]!.done, 12);
    expect(byTask[DailyTask.study]!.isDone, isFalse);
    // The puzzle of the day can't be read here (no network): not done.
    expect(byTask[DailyTask.puzzle]!.isDone, isFalse);
  });

  test('signed out: no daily training', () async {
    final container = await makeContainer();
    expect(await container.read(dailyTrainingProvider.future), isNull);
  });
}
