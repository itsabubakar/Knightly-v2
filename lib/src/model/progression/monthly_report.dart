import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/user/user_repository_providers.dart';
import 'package:sqflite/sqflite.dart';

/// A month of the calendar.
typedef Month = ({int year, int month});

extension MonthExtension on Month {
  DateTime get start => DateTime(year, month);
  DateTime get end => DateTime(year, month + 1);
  Month get previous => month == 1 ? (year: year - 1, month: 12) : (year: year, month: month - 1);
  int get daysInMonth => DateTime(year, month + 1, 0).day;

  /// "2026-11", for the records of the reports opened.
  String get key => '$year-${month.toString().padLeft(2, '0')}';
}

/// What the user did in a month, from Knightly's records: none of it needs an analysis.
typedef MonthActivity = ({
  int games,
  IMap<Speed, int> gamesBySpeed,
  int puzzles,
  Duration study,
  Duration analysis,

  /// The days of the month (1 to 31) the user did something: a game, a puzzle, a review, a study.
  ISet<int> activeDays,

  /// The longest run of active days in the month.
  int bestStreak,
});

/// How well the user played in a month: from the games with a saved analysis.
typedef MonthQuality = ({
  int analysedGames,

  /// The month's games without a saved analysis (to analyse on the phone).
  IList<GameId> unanalysed,
  int? accuracy,
  double? mistakesPerGame,
  double? blundersPerGame,

  /// The user's mistake tags of the month, most used first.
  IList<({String label, int count})> mistakeTags,

  /// How many of them Knightly put (auto tagging).
  int autoTagged,
});

/// A rating from the start of a month to its end.
typedef MonthRating = ({Perf perf, int start, int end});

/// A month's report: activity, quality and the month before, and the ratings over the month.
typedef MonthlyReport = ({
  Month month,
  MonthActivity activity,
  MonthQuality quality,
  MonthActivity previousActivity,
  MonthQuality previousQuality,
  IList<MonthRating> ratings,
});

/// A finished month in the list of reports.
typedef ReportMonth = ({Month month, int games, int activeDays, Duration study});

String _openedKey(Month month) => 'knightly.monthlyReportOpened.${month.key}';
const _noticeDismissedKey = 'knightly.monthlyReportNoticeDismissed';

/// Whether the report of [month] was opened.
bool isMonthlyReportOpened(Month month) =>
    LichessBinding.instance.sharedPreferences.getBool(_openedKey(month)) ?? false;

/// Records that the report of [month] was opened.
Future<void> markMonthlyReportOpened(Month month) =>
    LichessBinding.instance.sharedPreferences.setBool(_openedKey(month), true);

/// Whether the Home notice for the report of [month] was dismissed.
bool isMonthlyReportNoticeDismissed(Month month) =>
    LichessBinding.instance.sharedPreferences.getString(_noticeDismissedKey) == month.key;

/// Dismisses the Home notice for the report of [month].
Future<void> dismissMonthlyReportNotice(Month month) =>
    LichessBinding.instance.sharedPreferences.setString(_noticeDismissedKey, month.key);

/// The month that just ended.
Month lastFinishedMonth([DateTime? now]) {
  final today = now ?? DateTime.now();
  return (year: today.year, month: today.month).previous;
}

/// Every finished month since Knightly was first used, newest first.
final reportMonthsProvider = FutureProvider.autoDispose<IList<ReportMonth>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final userId = authUser.user.id.value;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final first =
      (await db.rawQuery(
            'SELECT MIN(t) AS t FROM ( '
            'SELECT MIN(createdAt) AS t FROM xp_event WHERE userId = ? '
            'UNION ALL SELECT MIN(finishedAt) FROM game_record WHERE userId = ? '
            'UNION ALL SELECT MIN(startedAt) FROM study_session WHERE userId = ?)',
            [userId, userId, userId],
          )).first['t']
          as int?;
  if (first == null) return const IListConst([]);
  final firstDate = DateTime.fromMillisecondsSinceEpoch(first);
  final last = lastFinishedMonth();
  final months = <ReportMonth>[];
  var month = last;
  while (!month.end.isBefore(DateTime(firstDate.year, firstDate.month, 2))) {
    final activity = await _activity(db, userId, month);
    months.add((
      month: month,
      games: activity.games,
      activeDays: activity.activeDays.length,
      study: activity.study,
    ));
    month = month.previous;
  }
  return months.lock;
}, name: 'ReportMonthsProvider');

/// What the user did in [month] (also the month going on, for Progress).
final monthActivityProvider = FutureProvider.autoDispose.family<MonthActivity, Month>((
  Ref ref,
  Month month,
) async {
  final authUser = ref.watch(authControllerProvider);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  return await _activity(db, authUser?.user.id.value ?? '', month);
}, name: 'MonthActivityProvider');

/// The report of [month], computed when asked for: tags and analyses added since show up.
final monthlyReportProvider = FutureProvider.autoDispose.family<MonthlyReport, Month>((
  Ref ref,
  Month month,
) async {
  final authUser = ref.watch(authControllerProvider);
  final userId = authUser?.user.id.value ?? '';
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final tags = ref.read(tagListProvider);
  final repository = ref.read(gameRepositoryProvider);

  Future<MonthQuality> quality(Month month) async {
    final games = await db.rawQuery(
      'SELECT g.id, a.evals IS NOT NULL AS analysed FROM game_record g '
      'LEFT JOIN game_analysis a ON a.gameId = g.id '
      'WHERE g.userId = ? AND g.finishedAt >= ? AND g.finishedAt < ? ORDER BY g.finishedAt',
      [userId, month.start.millisecondsSinceEpoch, month.end.millisecondsSinceEpoch],
    );
    final analysedIds = [
      for (final row in games)
        if (row['analysed'] == 1) GameId(row['id']! as String),
    ];
    final unanalysed = [
      for (final row in games)
        if (row['analysed'] != 1) GameId(row['id']! as String),
    ];

    // The accuracy, mistakes and blunders of the user (lichess's formulas) in each analysed game:
    // the side they played comes from lichess.
    final accuracies = <int>[];
    var mistakes = 0;
    var blunders = 0;
    if (analysedIds.isNotEmpty && authUser != null) {
      try {
        final exported = await repository.getGamesByIds(ISet(analysedIds));
        for (final game in exported) {
          final side = game.white.user?.id == authUser.user.id
              ? Side.white
              : game.black.user?.id == authUser.user.id
              ? Side.black
              : null;
          final saved = await loadLocalAnalysis(db, game.id);
          if (side == null || saved == null || saved.evals.any((eval) => eval == null)) continue;
          final evals = saved.evals.nonNulls.toList();
          // Games from a set position are left out: their first mover isn't known here.
          if (game.variant == Variant.fromPosition) continue;
          const firstMover = Side.white;
          final advice = [
            for (var i = 0; i + 1 < evals.length; i++)
              adviseMove(
                mover: i.isEven ? firstMover : firstMover.opposite,
                before: evals[i],
                after: evals[i + 1],
                bestSan: null,
              ),
          ];
          final summary = summarise(firstMover: firstMover, evals: evals, advice: advice);
          final mine = side == Side.white ? summary.white : summary.black;
          accuracies.add(mine.accuracy);
          mistakes += mine.mistakes;
          blunders += mine.blunders;
        }
      } catch (_) {
        // Offline: the accuracy waits.
      }
    }

    final tagRows = await db.rawQuery(
      'SELECT tag, COUNT(*) AS n, SUM(auto) AS auto FROM move_tag WHERE userId = ? '
      'AND createdAt >= ? AND createdAt < ? GROUP BY tag ORDER BY n DESC',
      [userId, month.start.millisecondsSinceEpoch, month.end.millisecondsSinceEpoch],
    );
    final mistakeRows = [
      for (final row in tagRows)
        if (tags.firstWhereOrNull((tag) => tag.id == row['tag']) case final tag?
            when tag.kind == TagKind.mistake)
          (tag: tag, row: row),
    ];
    return (
      analysedGames: accuracies.length,
      unanalysed: unanalysed.lock,
      accuracy: accuracies.isEmpty ? null : accuracies.average.round(),
      mistakesPerGame: accuracies.isEmpty ? null : mistakes / accuracies.length,
      blundersPerGame: accuracies.isEmpty ? null : blunders / accuracies.length,
      mistakeTags: [
        for (final (:tag, :row) in mistakeRows) (label: tag.label, count: row['n']! as int),
      ].lock,
      autoTagged: mistakeRows.fold(0, (sum, it) => sum + ((it.row['auto'] as num?)?.toInt() ?? 0)),
    );
  }

  // The ratings over the month, for the time controls played in it.
  final ratings = <MonthRating>[];
  if (authUser != null) {
    try {
      final history = await ref.read(userRatingHistoryProvider(authUser.user.id).future);
      for (final perfHistory in history) {
        final inMonth = perfHistory.points.where(
          (p) => !p.date.isBefore(month.start) && p.date.isBefore(month.end),
        );
        if (inMonth.isEmpty) continue;
        final before = perfHistory.points.lastWhereOrNull((p) => p.date.isBefore(month.start));
        ratings.add((
          perf: perfHistory.perf,
          start: (before ?? inMonth.first).elo,
          end: inMonth.last.elo,
        ));
      }
    } catch (_) {
      // Offline: without the ratings.
    }
  }

  return (
    month: month,
    activity: await _activity(db, userId, month),
    quality: await quality(month),
    previousActivity: await _activity(db, userId, month.previous),
    previousQuality: await quality(month.previous),
    ratings: ratings.lock,
  );
}, name: 'MonthlyReportProvider');

Future<MonthActivity> _activity(Database db, String userId, Month month) async {
  final from = month.start.millisecondsSinceEpoch;
  final to = month.end.millisecondsSinceEpoch;
  final games = await db.rawQuery(
    'SELECT speed, finishedAt FROM game_record WHERE userId = ? AND finishedAt >= ? '
    'AND finishedAt < ?',
    [userId, from, to],
  );
  final events = await db.rawQuery(
    'SELECT source, createdAt FROM xp_event WHERE userId = ? AND createdAt >= ? AND createdAt < ?',
    [userId, from, to],
  );
  final sessions = await db.rawQuery(
    'SELECT category, startedAt, durationSeconds FROM study_session WHERE userId = ? '
    'AND startedAt >= ? AND startedAt < ?',
    [userId, from, to],
  );
  int dayOf(Object? millis) => DateTime.fromMillisecondsSinceEpoch(millis! as int).day;
  final activeDays = {
    for (final row in games) dayOf(row['finishedAt']),
    for (final row in events) dayOf(row['createdAt']),
    for (final row in sessions) dayOf(row['startedAt']),
  };
  var best = 0;
  var run = 0;
  for (var day = 1; day <= month.daysInMonth; day++) {
    run = activeDays.contains(day) ? run + 1 : 0;
    if (run > best) best = run;
  }
  Duration time(bool Function(String category) category) => Duration(
    seconds: sessions
        .where((row) => category(row['category']! as String))
        .map((row) => row['durationSeconds']! as int)
        .sum,
  );
  final bySpeed = <Speed, int>{};
  for (final row in games) {
    final speed = Speed.values.firstWhereOrNull((s) => s.name == row['speed']);
    if (speed != null) bySpeed[speed] = (bySpeed[speed] ?? 0) + 1;
  }
  return (
    games: games.length,
    gamesBySpeed: bySpeed.lock,
    puzzles: events.where((row) => row['source'] == 'puzzle').length,
    study: time((category) => category != 'analysis'),
    analysis: time((category) => category == 'analysis'),
    activeDays: activeDays.lock,
    bestStreak: best,
  );
}
