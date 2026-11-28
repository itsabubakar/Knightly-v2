import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/streak.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

void main() {
  group('DailyGoals', () {
    test('defaults to Regular, one task a day for the streak', () {
      const goals = DailyGoals.defaults;
      expect(goals.preset, DailyGoalsPreset.regular);
      expect(goals.tasksOn, DailyTask.values);
      expect(goals.tasksForStreak, 1);
    });

    test('a preset keeps the streak rule; a changed target makes the goals custom', () {
      final goals = DailyGoalsPreset.serious.goals(const DailyGoals(streakTasks: 2));
      expect(goals.preset, DailyGoalsPreset.serious);
      expect(goals.games, 3);
      expect(goals.streakTasks, 2);
      expect(goals.copyWith(studyMinutes: 60).preset, isNull);
    });

    test('normalized: a task stays on, the streak rule fits the tasks on', () {
      const allOff = DailyGoals(puzzle: false, play: false, review: false, study: false);
      expect(allOff.normalized.tasksOn, [DailyTask.puzzle]);

      // 3 tasks for the streak, then only 2 tasks on: the rule becomes All.
      final fewer = const DailyGoals(streakTasks: 3, review: false, study: false).normalized;
      expect(fewer.streakAll, isTrue);
      expect(fewer.tasksForStreak, 2);
    });

    test('keepsStreak counts the tasks on that reach their target', () {
      const goals = DailyGoals(games: 2, review: false, streakTasks: 2);
      // 2 games and 25 minutes of study: 2 tasks done (the review is off).
      const counts = DailyCounts(games: 2, reviews: 3, studySeconds: 25 * 60);
      expect(goals.tasksDone(counts), 2);
      expect(goals.keepsStreak(counts), isTrue);
      // One game is short of the target.
      expect(goals.keepsStreak(const DailyCounts(games: 1, studySeconds: 25 * 60)), isFalse);
      expect(goals.copyWith(streakAll: true).keepsStreak(counts), isFalse);
    });
  });

  group('streak with the daily goals', () {
    test('a day counts when enough tasks are done; settled days keep their outcome', () async {
      final container = await makeContainer(authUser: fakeAuthUser);
      final db = await container.read(knightlyDatabaseProvider.future);
      final userId = fakeAuthUser.user.id.value;
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
      await db.insert('kv', {
        'key': 'progression:$userId',
        'value': jsonEncode({
          'startedAt': DateTime(now.year, now.month, now.day - 3).millisecondsSinceEpoch,
        }),
      });
      // Today: a game and a tagged move, 2 of the 4 tasks.
      await db.insert('game_record', {
        'id': 'today000',
        'userId': userId,
        'speed': 'rapid',
        'result': 'win',
        'finishedAt': now.millisecondsSinceEpoch,
      });
      await db.insert('xp_event', {
        'id': 'tag:abc:12:pin',
        'userId': userId,
        'source': 'tag',
        'xp': 1,
        'createdAt': now.millisecondsSinceEpoch,
      });

      Future<int> currentStreak() async {
        container.invalidate(progressionProvider);
        return (await container.read(progressionProvider.future))!.currentStreak;
      }

      expect(await currentStreak(), 1);

      final goals = container.read(dailyGoalsProvider.notifier);
      await goals.setStreakTasks(3);
      expect(await currentStreak(), 0);
      await goals.setStreakTasks(2);
      expect(await currentStreak(), 1);

      // Yesterday, settled as counted (with an earlier rule): it stays counted, though its single
      // game falls short of 2 tasks now.
      await db.insert('game_record', {
        'id': 'yester00',
        'userId': userId,
        'speed': 'rapid',
        'result': 'win',
        'finishedAt': yesterday.millisecondsSinceEpoch,
      });
      await db.insert('kv', {
        'key': 'streak:$userId',
        'value': jsonEncode({
          'processedUntil': Day.of(yesterday).key,
          'frozen': <String>[],
          'counted': [Day.of(yesterday).key],
        }),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      expect(await currentStreak(), 2);
    });
  });
}
