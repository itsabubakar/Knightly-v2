import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/progression/monthly_report.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

void main() {
  test(
    "a month's activity: games by speed, puzzles, study and analysis apart, active days",
    () async {
      final container = await makeContainer(authUser: fakeAuthUser);
      final db = await container.read(knightlyDatabaseProvider.future);
      int at(int day) => DateTime(2026, 11, day, 12).millisecondsSinceEpoch;

      // Rapid games on the 2nd and 3rd, a classical one on the 10th; one in October.
      for (final (id, speed, day) in [
        ('a', 'rapid', 2),
        ('b', 'rapid', 3),
        ('c', 'classical', 10),
      ]) {
        await db.insert('game_record', {
          'id': id,
          'userId': 'testuser',
          'speed': speed,
          'result': 'win',
          'finishedAt': at(day),
        });
      }
      await db.insert('game_record', {
        'id': 'd',
        'userId': 'testuser',
        'speed': 'rapid',
        'result': 'win',
        'finishedAt': DateTime(2026, 10, 30).millisecondsSinceEpoch,
      });
      // A puzzle on the 4th: the 2nd to the 4th in a row.
      await db.insert('xp_event', {
        'id': 'puzzle:1',
        'userId': 'testuser',
        'source': 'puzzle',
        'xp': 5,
        'createdAt': at(4),
      });
      // 20 minutes of study and 10 of analysis on the 10th.
      for (final (category, seconds) in [('openings', 1200), ('analysis', 600)]) {
        await db.insert('study_session', {
          'userId': 'testuser',
          'category': category,
          'mode': 'stopwatch',
          'startedAt': at(10),
          'durationSeconds': seconds,
        });
      }

      final activity = await container.read(monthActivityProvider((year: 2026, month: 11)).future);
      expect(activity.games, 3);
      expect(activity.gamesBySpeed[Speed.rapid], 2);
      expect(activity.gamesBySpeed[Speed.classical], 1);
      expect(activity.puzzles, 1);
      expect(activity.study, const Duration(minutes: 20));
      expect(activity.analysis, const Duration(minutes: 10));
      expect(activity.activeDays, {2, 3, 4, 10});
      expect(activity.bestStreak, 3);
    },
  );
}
