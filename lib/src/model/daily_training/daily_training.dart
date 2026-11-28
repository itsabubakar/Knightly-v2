import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/streak.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_providers.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart';

export 'package:lichess_mobile/src/model/daily_training/daily_goals.dart' show DailyTask;

/// How far a task is today: [done] out of [target] (games, puzzles, minutes...).
typedef DailyTaskProgress = ({DailyTask task, int done, int target});

extension DailyTaskProgressExtension on DailyTaskProgress {
  bool get isDone => done >= target;
}

/// Today's training: each task on in the goals ([dailyGoalsProvider]), how far it is.
final dailyTrainingProvider = FutureProvider.autoDispose<IList<DailyTaskProgress>?>((
  Ref ref,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final goals = ref.watch(dailyGoalsProvider);
  // Counted again when what they count changes: the synced games, puzzles and reviews (the
  // progression), the study sessions.
  ref.watch(progressionProvider);
  ref.watch(studySessionsProvider);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final now = DateTime.now();
  final today = Day.of(now);

  // The puzzle of the day, noted for today so that it's known later (the streak counts it). Not
  // waited for: the card shows at once, and this item is checked again once the puzzle is known.
  final daily = ref.watch(dailyPuzzleProvider).value;
  if (daily != null) await recordDailyPuzzle(db, today, daily.puzzle.id.value);

  final counts =
      (await readDailyCounts(
        db,
        authUser.user.id,
        since: DateTime(now.year, now.month, now.day),
      ))[today] ??
      const DailyCounts();
  return [
    for (final task in goals.tasksOn)
      (task: task, done: counts.of(task), target: goals.target(task)),
  ].toIList();
}, name: 'DailyTrainingProvider');
