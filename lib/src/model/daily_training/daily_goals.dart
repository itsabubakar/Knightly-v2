import 'dart:convert';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/streak.dart';
import 'package:lichess_mobile/src/model/settings/preferences_storage.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

part 'daily_goals.freezed.dart';
part 'daily_goals.g.dart';

/// The training of each day, checked off on its own as it's done.
enum DailyTask() {
  /// Solve lichess's puzzle of the day.
  puzzle,

  /// Finish a game.
  play,

  /// Review a game: tag a move, or go through a game to its last move.
  review,

  /// Study: lichess studies (the clock under the board) or sessions logged; not the analysis
  /// board, whose time counts apart.
  study,
}

/// The targets a game, review or study task can be given.
const kDailyGamesChoices = [1, 2, 3, 4, 5];
const kDailyReviewsChoices = [1, 2, 3, 4, 5];
const kDailyStudyMinutesChoices = [10, 15, 20, 30, 45, 60];

/// A set of goals to start from.
enum DailyGoalsPreset() {
  light,
  regular,
  serious;

  /// The goals of this preset, with the streak rule of [current].
  DailyGoals goals(DailyGoals current) => switch (this) {
    light => current.copyWith(
      puzzle: true,
      play: true,
      games: 1,
      review: false,
      reviews: 1,
      study: true,
      studyMinutes: 10,
    ),
    regular => current.copyWith(
      puzzle: true,
      play: true,
      games: 1,
      review: true,
      reviews: 1,
      study: true,
      studyMinutes: 20,
    ),
    serious => current.copyWith(
      puzzle: true,
      play: true,
      games: 3,
      review: true,
      reviews: 2,
      study: true,
      studyMinutes: 45,
    ),
  };
}

/// What Today's training asks for each day, and how many of its tasks keep the streak.
@Freezed(fromJson: true, toJson: true)
sealed class DailyGoals with _$DailyGoals implements Serializable {
  const factory({
    @Default(true) bool puzzle,
    @Default(true) bool play,
    @Default(1) int games,
    @Default(true) bool review,
    @Default(1) int reviews,
    @Default(true) bool study,
    @Default(20) int studyMinutes,

    /// Whether all the tasks on must be done for a day to count in the streak.
    @Default(false) bool streakAll,

    /// Otherwise, how many of them.
    @Default(1) int streakTasks,
  }) = _DailyGoals;

  /// The Regular preset, one task a day for the streak.
  static const defaults = DailyGoals();

  factory fromJson(Map<String, dynamic> json) {
    try {
      return _$DailyGoalsFromJson(json);
    } catch (e) {
      return defaults;
    }
  }
}

extension DailyGoalsExtension on DailyGoals {
  bool isOn(DailyTask task) => switch (task) {
    DailyTask.puzzle => puzzle,
    DailyTask.play => play,
    DailyTask.review => review,
    DailyTask.study => study,
  };

  /// The tasks on, in display order.
  IList<DailyTask> get tasksOn => DailyTask.values.where(isOn).toIList();

  /// The target of [task]: puzzles, games, reviews or study minutes.
  int target(DailyTask task) => switch (task) {
    DailyTask.puzzle => 1,
    DailyTask.play => games,
    DailyTask.review => reviews,
    DailyTask.study => studyMinutes,
  };

  /// The tasks to do for a day to count in the streak.
  int get tasksForStreak => streakAll ? tasksOn.length : math.min(streakTasks, tasksOn.length);

  /// The preset these goals match, if any (the streak rule aside).
  DailyGoalsPreset? get preset =>
      DailyGoalsPreset.values.firstWhereOrNull((preset) => preset.goals(this) == this);

  /// These goals made consistent: at least one task on, a streak rule within the tasks on.
  DailyGoals get normalized {
    var goals = this;
    if (goals.tasksOn.isEmpty) goals = goals.copyWith(puzzle: true);
    final streakTasks = math.max(1, goals.streakTasks);
    return goals.copyWith(
      streakTasks: streakTasks,
      streakAll: goals.streakAll || streakTasks >= goals.tasksOn.length,
    );
  }

  /// How many of the tasks on are done, with [counts] (a day's activity).
  int tasksDone(DailyCounts counts) =>
      tasksOn.where((task) => counts.of(task) >= target(task)).length;

  /// Whether a day with [counts] counts in the streak.
  bool keepsStreak(DailyCounts counts) => tasksDone(counts) >= tasksForStreak;
}

/// Storage key of whether the user chose their daily goals once (on Home or in the goals sheet).
const kDailyGoalsChosenKey = 'knightly.dailyGoalsChosen';

/// Whether the user chose their daily goals once: until then, Home's Today's training asks.
final dailyGoalsChosenProvider = NotifierProvider<DailyGoalsChosen, bool>(
  DailyGoalsChosen.new,
  name: 'DailyGoalsChosenProvider',
);

class DailyGoalsChosen() extends Notifier<bool> {
  @override
  bool build() => LichessBinding.instance.sharedPreferences.getBool(kDailyGoalsChosenKey) ?? false;

  Future<void> markChosen() async {
    if (state) return;
    state = true;
    await LichessBinding.instance.sharedPreferences.setBool(kDailyGoalsChosenKey, true);
  }
}

final dailyGoalsProvider = NotifierProvider<DailyGoalsPreferences, DailyGoals>(
  DailyGoalsPreferences.new,
  name: 'DailyGoalsProvider',
);

class DailyGoalsPreferences()
    extends Notifier<DailyGoals>
    with SessionPreferencesStorage<DailyGoals> {
  @override
  @protected
  PrefCategory get prefCategory => PrefCategory.dailyGoals;

  @override
  @protected
  DailyGoals defaults({LightUser? user}) => DailyGoals.defaults;

  @override
  DailyGoals fromJson(Map<String, dynamic> json) => DailyGoals.fromJson(json);

  @override
  DailyGoals build() => fetch();

  Future<void> setPreset(DailyGoalsPreset preset) => save(preset.goals(state).normalized);

  /// Turns [task] on or off; the last task on stays on.
  Future<void> toggleTask(DailyTask task) {
    final on = !state.isOn(task);
    if (!on && state.tasksOn.length <= 1) return Future.value();
    return save(
      switch (task) {
        DailyTask.puzzle => state.copyWith(puzzle: on),
        DailyTask.play => state.copyWith(play: on),
        DailyTask.review => state.copyWith(review: on),
        DailyTask.study => state.copyWith(study: on),
      }.normalized,
    );
  }

  /// Sets the target of [task] (the puzzle of the day is always one puzzle).
  Future<void> setTarget(DailyTask task, int target) => save(switch (task) {
    DailyTask.puzzle => state,
    DailyTask.play => state.copyWith(games: target),
    DailyTask.review => state.copyWith(reviews: target),
    DailyTask.study => state.copyWith(studyMinutes: target),
  });

  /// Sets how many tasks keep the streak: [tasks], or all of them when null.
  Future<void> setStreakTasks(int? tasks) => save(
    (tasks == null
            ? state.copyWith(streakAll: true)
            : state.copyWith(streakAll: false, streakTasks: tasks))
        .normalized,
  );
}

/// The storage key of the goals of [userId].
String dailyGoalsStorageKey(UserId userId) =>
    '${PrefCategory.dailyGoals.storageKey}.${userId.value}';

/// The goals of [userId] as stored, for the code that runs without a ref (the progression).
DailyGoals readStoredDailyGoals(UserId userId) => parseStoredDailyGoals(
  LichessBinding.instance.sharedPreferences.getString(dailyGoalsStorageKey(userId)),
);

/// The goals saved as [stored] (null: the defaults), for the background check, which reads the
/// storage itself.
DailyGoals parseStoredDailyGoals(String? stored) {
  if (stored == null) return DailyGoals.defaults;
  try {
    return DailyGoals.fromJson(jsonDecode(stored) as Map<String, dynamic>);
  } catch (_) {
    return DailyGoals.defaults;
  }
}

/// A day's activity, as the daily tasks count it.
@immutable
class const DailyCounts({
  /// Whether the puzzle of the day was solved.
  final bool puzzle = false,

  /// The games finished.
  final int games = 0,

  /// The moves tagged and the games gone through to the end.
  final int reviews = 0,

  /// The time studied (not on the analysis board).
  final int studySeconds = 0,
}) {
  int get studyMinutes => studySeconds ~/ 60;

  /// How far [task] is: puzzles, games, reviews or study minutes.
  int of(DailyTask task) => switch (task) {
    DailyTask.puzzle => puzzle ? 1 : 0,
    DailyTask.play => games,
    DailyTask.review => reviews,
    DailyTask.study => studyMinutes,
  };

  DailyCounts copyWith({bool? puzzle, int? games, int? reviews, int? studySeconds}) => DailyCounts(
    puzzle: puzzle ?? this.puzzle,
    games: games ?? this.games,
    reviews: reviews ?? this.reviews,
    studySeconds: studySeconds ?? this.studySeconds,
  );
}

const _kDailyPuzzleKey = 'daily_puzzle:';

String _dailyPuzzleKey(Day day) => '$_kDailyPuzzleKey${day.key}';

/// Notes [puzzleId] as the puzzle of the day of [day] (the first one seen that day), so that
/// later days can tell whether it was solved.
///
/// A puzzle noted that was an earlier day's (still shown, not yet replaced by lichess's new one:
/// the previous day's, or one solved before the day began) gives way to the new one when it comes.
Future<void> recordDailyPuzzle(Database db, Day day, String puzzleId) async {
  Future<String?> noted(Day day) async =>
      (await db.query(
            'kv',
            columns: ['value'],
            where: 'key = ?',
            whereArgs: [_dailyPuzzleKey(day)],
          )).firstOrNull?['value']
          as String?;
  final current = await noted(day);
  if (current == puzzleId) return;
  final dayStart = DateTime(day.dateTime.year, day.dateTime.month, day.dateTime.day);
  final isStale =
      current != null &&
      (current == await noted(Day.of(day.dateTime.subtract(const Duration(days: 1)))) ||
          (await db.query(
            'xp_event',
            columns: ['id'],
            where: 'id = ? AND createdAt < ?',
            whereArgs: ['puzzle:$current', dayStart.millisecondsSinceEpoch],
            limit: 1,
          )).isNotEmpty);
  if (current != null && !isStale) return;
  await db.insert('kv', {
    'key': _dailyPuzzleKey(day),
    'value': puzzleId,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

/// The activity of [userId] on each day since [since] (local days), as the daily tasks count it.
///
/// [trainingAsGame] counts a training session (openings, mistakes) as a game, as the streak does.
Future<Map<Day, DailyCounts>> readDailyCounts(
  Database db,
  UserId userId, {
  required DateTime since,
  bool trainingAsGame = false,
}) async {
  final from = since.millisecondsSinceEpoch;
  final counts = <Day, DailyCounts>{};
  void add(int millis, DailyCounts Function(DailyCounts) update) {
    final day = Day.of(DateTime.fromMillisecondsSinceEpoch(millis));
    counts[day] = update(counts[day] ?? const DailyCounts());
  }

  for (final row in await db.query(
    'game_record',
    columns: ['finishedAt'],
    where: 'userId = ? AND finishedAt >= ?',
    whereArgs: [userId.value, from],
  )) {
    add(row['finishedAt']! as int, (c) => c.copyWith(games: c.games + 1));
  }

  final events = await db.query(
    'xp_event',
    columns: ['source', 'createdAt'],
    where: "userId = ? AND source IN ('tag', 'review', 'training') AND createdAt >= ?",
    whereArgs: [userId.value, from],
  );
  for (final row in events) {
    final millis = row['createdAt']! as int;
    switch (row['source']) {
      case 'tag' || 'review':
        add(millis, (c) => c.copyWith(reviews: c.reviews + 1));
      case 'training' when trainingAsGame:
        add(millis, (c) => c.copyWith(games: c.games + 1));
    }
  }

  for (final row in await db.query(
    'study_session',
    columns: ['startedAt', 'durationSeconds'],
    // The studies, not the analysis board (its time counts apart).
    where: "userId = ? AND startedAt >= ? AND category != 'analysis'",
    whereArgs: [userId.value, from],
  )) {
    final seconds = row['durationSeconds']! as int;
    add(row['startedAt']! as int, (c) => c.copyWith(studySeconds: c.studySeconds + seconds));
  }

  // The puzzle of the day: the one noted for the day (when Home showed it), solved that day or
  // later. A day without one noted has no puzzle done: another puzzle solved that day isn't the
  // daily one; nor is a puzzle solved before the day began (an earlier day's, still shown).
  final dailyPuzzles = {
    for (final row in await db.query('kv', where: 'key LIKE ?', whereArgs: ['$_kDailyPuzzleKey%']))
      Day.parse((row['key']! as String).substring(_kDailyPuzzleKey.length)):
          row['value']! as String,
  };
  final solvedAt = {
    for (final row in await db.query(
      'xp_event',
      columns: ['id', 'createdAt'],
      where: "userId = ? AND source = 'puzzle'",
      whereArgs: [userId.value],
    ))
      row['id']! as String: row['createdAt']! as int,
  };
  for (final MapEntry(key: day, value: id) in dailyPuzzles.entries) {
    if (day.dateTime.isBefore(DateTime(since.year, since.month, since.day))) continue;
    final dayStart = DateTime(day.dateTime.year, day.dateTime.month, day.dateTime.day);
    if (solvedAt['puzzle:$id'] case final at? when at >= dayStart.millisecondsSinceEpoch) {
      counts[day] = (counts[day] ?? const DailyCounts()).copyWith(puzzle: true);
    }
  }
  return counts;
}

/// Where today's training stands, for its reminders: whether all the tasks on are done, and
/// whether today counts in the streak.
///
/// Adds to what Knightly has recorded the lichess activity it hasn't synced yet: the games finished
/// today ([lichessGameIds]) and the puzzles solved today ([lichessSolvedPuzzles]), which solve the
/// task if one is today's puzzle of the day ([dailyPuzzleId], or the one noted for today).
Future<({bool trainingDone, bool todayCounts})> readTodayTraining(
  Database db,
  UserId userId,
  DailyGoals goals, {
  required DateTime now,
  Set<String> lichessGameIds = const {},
  Set<String> lichessSolvedPuzzles = const {},
  String? dailyPuzzleId,
}) async {
  final today = Day.of(now);
  final start = DateTime(now.year, now.month, now.day);
  final recordedGames = {
    for (final row in await db.query(
      'game_record',
      columns: ['id'],
      where: 'userId = ? AND finishedAt >= ?',
      whereArgs: [userId.value, start.millisecondsSinceEpoch],
    ))
      row['id']! as String,
  };
  final unsyncedGames = lichessGameIds.difference(recordedGames).length;
  final puzzleId =
      dailyPuzzleId ??
      (await db.query(
            'kv',
            columns: ['value'],
            where: 'key = ?',
            whereArgs: [_dailyPuzzleKey(today)],
          )).firstOrNull?['value']
          as String?;
  final puzzleSolved = puzzleId != null && lichessSolvedPuzzles.contains(puzzleId);
  DailyCounts withLichess(DailyCounts counts) =>
      counts.copyWith(games: counts.games + unsyncedGames, puzzle: counts.puzzle || puzzleSolved);
  final counts = withLichess(
    (await readDailyCounts(db, userId, since: start))[today] ?? const DailyCounts(),
  );
  // The streak counts a training session (openings, mistakes) as a game.
  final streakCounts = withLichess(
    (await readDailyCounts(db, userId, since: start, trainingAsGame: true))[today] ??
        const DailyCounts(),
  );
  return (
    trainingDone: goals.tasksDone(counts) >= goals.tasksOn.length,
    todayCounts: goals.keepsStreak(streakCounts),
  );
}
