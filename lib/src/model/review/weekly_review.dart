import 'package:dartchess/dartchess.dart' show Move, Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart' show ClockData;
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/game/game_status.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/weekly_plan.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('WeeklyReview');

typedef _LichessGame = ({
  String id,
  String opponent,
  Side side,
  GameResult? result,
  DateTime playedAt,
  String? lastFen,
  Move? lastMove,
  String timeControl,
});

/// The XP for a weekly review finished.
const kWeeklyReviewXp = 50;

/// How many of the week's games the review asks to look at.
const kWeeklyGamesToReview = 3;

/// How well the user kept their rule during a week.
enum RuleKept(final String label) {
  always('Always'),
  mostly('Mostly'),
  rarely('Rarely'),
}

/// A weekly review the user finished: what they chose for the next week, and what they did in it.
typedef WeeklyReviewRecord = ({
  String weekKey,
  String? focusTag,
  String? rule,

  /// How well they kept the rule of the week before.
  RuleKept? ruleKept,
  DateTime doneAt,

  /// The practice planned for the next week; null for a review finished before plans.
  WeeklyPlan? plan,

  /// The games reviewed, the positions redone (and right the first time), the moves tagged.
  int gamesReviewed,
  int cardsDone,
  int cardsRight,
  int tagged,
});

/// A game of the week.
typedef WeekGame = ({
  GameId id,
  String opponent,
  Side side,
  GameResult? result,
  DateTime playedAt,

  /// The mistakes the analysis flagged in it (its mistake cards).
  int flagged,

  /// Whether the user reviewed it: went through it to the end, tagged or judged it.
  bool reviewed,

  /// Its final position and last move, for a thumbnail; null when not known.
  String? lastFen,
  Move? lastMove,

  /// Its speed and clock: "Rapid 10+5", "Correspondence"; empty when not known.
  String timeControl,
});

/// "Rapid 10+5", "Blitz 3+2", "Correspondence": a game's [speed] and [clock].
String timeControlLabel(Speed speed, ClockData? clock) {
  final name = switch (speed) {
    Speed.ultraBullet => 'UltraBullet',
    Speed.bullet => 'Bullet',
    Speed.blitz => 'Blitz',
    Speed.rapid => 'Rapid',
    Speed.classical => 'Classical',
    Speed.correspondence => 'Correspondence',
  };
  if (clock == null) return name;
  final seconds = clock.initial.inSeconds;
  final minutes = switch (seconds) {
    15 => '¼',
    30 => '½',
    45 => '¾',
    90 => '1½',
    _ => seconds % 60 == 0 ? '${seconds ~/ 60}' : (seconds / 60).toStringAsFixed(1),
  };
  return '$name $minutes+${clock.increment.inSeconds}';
}

/// Why [game] is worth a look, after its result: "3 flagged moves", "no flagged moves".
String weekGameWhy(WeekGame game) => switch (game.flagged) {
  0 => game.result == GameResult.loss ? 'a loss to look at' : 'no flagged moves',
  1 => '1 flagged move',
  final n => '$n flagged moves',
};

/// "Won", "Drawn", "Lost", "Playing": the result of a week's game.
String weekGameResult(WeekGame game) => switch (game.result) {
  GameResult.win => 'Won',
  GameResult.draw => 'Drawn',
  GameResult.loss => 'Lost',
  null => 'Playing',
};

/// Why [game] is worth reviewing, in a few words: "Lost · 3 flagged moves", "Won, but 2 flagged
/// moves".
String weekGameReason(WeekGame game) {
  final flagged = game.flagged == 0
      ? null
      : '${game.flagged} flagged ${game.flagged == 1 ? 'move' : 'moves'}';
  return switch (game.result) {
    GameResult.loss => flagged == null ? 'Lost' : 'Lost · $flagged',
    GameResult.draw => flagged == null ? 'Drawn' : 'Drawn · $flagged',
    GameResult.win => flagged == null ? 'Won' : 'Won, but $flagged',
    null => flagged ?? 'Still going',
  };
}

/// A tag's latest case in a week: the game and move, to open it.
typedef FocusCase = ({GameId gameId, int ply, String san, String opponent, DateTime playedAt});

/// A tag as a focus for the next week (or a good habit): this week's moves and the games they
/// were in, against the 4 weeks before, and the game phase most of this week's were in.
typedef FocusOption = ({String tagId, int thisWeek, int games, double usual, GamePhase? phase});

/// The week of a weekly review, and what it's made of.
@immutable
class const WeeklyReviewData({
  /// The key of the week: the date the review was ready, "2026-11-28".
  required final String weekKey,
  required final InsightsRange window,

  /// The review of this week, once finished.
  required final WeeklyReviewRecord? done,

  /// The last review finished before this week's: its focus and rule are this week's.
  required final WeeklyReviewRecord? previous,

  /// The games of the week, the most worth reviewing first.
  required final IList<WeekGame> games,

  /// The mistake cards of the week's games.
  required final IList<String> cardIds,

  /// The week's flagged moves without a tag.
  required final int toTag,

  /// The mistake tags with their moves this week and usually.
  required final IList<FocusOption> focusOptions,

  /// The focus of the week before: its moves this week and the week before.
  required final ({int thisWeek, int weekBefore})? focusCounts,

  /// The good tags (good moves, good plans) with their moves this week and usually.
  final IList<FocusOption> goodOptions = const IListConst([]),

  /// The focus of the week before: its moves in each of the last 8 weeks (this one last), its
  /// weekly average over the 4 weeks before this one, and its latest case this week.
  final IList<int> focusSeries = const IListConst([]),
  final double? focusUsual,
  final FocusCase? focusCase,

  /// How the plan chosen in the last review went this week.
  final PlanProgress? planProgress,

  /// The days with a game this week.
  final int activeDays = 0,
}) {
  /// The games to review: up to [kWeeklyGamesToReview], the most worth it first.
  IList<WeekGame> get toReview => games.take(kWeeklyGamesToReview).toIList();

  /// The rule of this week: the one chosen in the last review.
  String? get rule => previous?.rule;
}

String weekKeyOf(DateTime readyAt) => DateFormat('yyyy-MM-dd').format(readyAt);

/// The week a review ready at [readyAt] covers: the 7 days before it.
InsightsRange weekWindow(DateTime readyAt) =>
    (from: readyAt.subtract(const Duration(days: 7)), to: readyAt);

/// The order of the games to review: losses with flagged moves first, then the other games with
/// flagged moves (a win can have been thrown away and won back), then the other losses, then the
/// rest; the most flagged first in each.
int compareWeekGames(WeekGame a, WeekGame b) {
  int rank(WeekGame g) => switch ((g.result, g.flagged > 0)) {
    (GameResult.loss, true) => 0,
    (_, true) => 1,
    (GameResult.loss, false) => 2,
    _ => 3,
  };
  final byRank = rank(a).compareTo(rank(b));
  return byRank != 0 ? byRank : b.flagged.compareTo(a.flagged);
}

/// The mistake tags of [games] as focus options for the week [window]: their moves this week
/// against their weekly average over the 4 weeks before.
IList<FocusOption> focusOptionsOf(
  Iterable<ReviewedGame> games,
  InsightsRange window, {
  required TagKind? Function(String tagId) kindOf,
  TagKind kind = TagKind.mistake,
}) {
  bool inRange(DateTime date, InsightsRange r) => !date.isBefore(r.from) && date.isBefore(r.to);
  final before = (from: window.from.subtract(const Duration(days: 28)), to: window.from);
  final ids = {
    for (final game in games)
      if (inRange(game.info.playedAt, window) || inRange(game.info.playedAt, before))
        for (final tag in game.tags)
          if (kindOf(tag.tagId) == kind) tag.tagId,
  };
  int gamesIn(String tagId, InsightsRange r) => games
      .where((game) => inRange(game.info.playedAt, r) && game.tags.any((t) => t.tagId == tagId))
      .length;
  List<MoveTag> movesIn(String tagId, InsightsRange r) => [
    for (final game in games)
      if (inRange(game.info.playedAt, r))
        for (final tag in game.tags)
          if (tag.tagId == tagId) tag,
  ];
  return ([
    for (final id in ids)
      () {
        final week = movesIn(id, window);
        final phases = week.map((tag) => phaseOfPly(tag.ply)).toList();
        GamePhase? phase;
        var most = 0;
        for (final p in GamePhase.values) {
          final n = phases.where((x) => x == p).length;
          if (n > most) (phase, most) = (p, n);
        }
        return (
          tagId: id,
          thisWeek: week.length,
          games: gamesIn(id, window),
          usual: movesIn(id, before).length / 4,
          phase: phase,
        );
      }(),
  ]..sort((a, b) => b.thisWeek.compareTo(a.thisWeek))).toIList();
}

WeeklyReviewRecord _recordOf(Map<String, Object?> row) => (
  weekKey: row['weekKey']! as String,
  focusTag: row['focusTag'] as String?,
  rule: row['rule'] as String?,
  ruleKept: switch (row['ruleKept']) {
    final String name => RuleKept.values.asNameMap()[name],
    _ => null,
  },
  doneAt: DateTime.fromMillisecondsSinceEpoch(row['doneAt']! as int),
  plan: decodeWeeklyPlan(row['plan']),
  gamesReviewed: row['gamesReviewed'] as int? ?? 0,
  cardsDone: row['cardsDone'] as int? ?? 0,
  cardsRight: row['cardsRight'] as int? ?? 0,
  tagged: row['tagged'] as int? ?? 0,
);

/// The moves of [tagId] tagged in [range].
List<({ReviewedGame game, MoveTag tag})> _casesIn(
  Iterable<ReviewedGame> games,
  String tagId,
  InsightsRange range,
) => [
  for (final g in games)
    if (!g.info.playedAt.isBefore(range.from) && g.info.playedAt.isBefore(range.to))
      for (final tag in g.tags)
        if (tag.tagId == tagId) (game: g, tag: tag),
];

/// How the [plan] went in [window]: the puzzles solved, and the days with positions redone.
Future<PlanProgress> planProgressOf(
  Database db,
  UserId userId,
  WeeklyPlan plan,
  InsightsRange window,
) async {
  final rows = await db.query(
    'xp_event',
    columns: ['source', 'createdAt'],
    where: "userId = ? AND source IN ('puzzle', 'training') AND createdAt >= ? AND createdAt < ?",
    whereArgs: [userId.value, window.from.millisecondsSinceEpoch, window.to.millisecondsSinceEpoch],
  );
  final days = <String>{};
  var puzzles = 0;
  for (final row in rows) {
    if (row['source'] == 'puzzle') {
      puzzles++;
    } else {
      final at = DateTime.fromMillisecondsSinceEpoch(row['createdAt']! as int);
      days.add('${at.year}-${at.month}-${at.day}');
    }
  }
  return (
    puzzles: puzzles,
    puzzleTarget: plan.puzzlesPerDay == null ? null : plan.puzzlesPerDay! * 7,
    redoDone: days.length.clamp(0, plan.redoDays.length),
    redoPlanned: plan.redoDays.length,
  );
}

/// The weekly review of the week ready at the last review time (from the reminder settings), for
/// the signed in user; null when signed out.
final weeklyReviewProvider = FutureProvider.autoDispose<WeeklyReviewData?>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final userId = authUser.user.id;
  final prefs = ref.watch(reminderPrefsProvider);
  final readyAt = lastWeeklyReviewTime(prefs.weeklyDay, prefs.weeklyTime, DateTime.now());
  final key = weekKeyOf(readyAt);
  final window = weekWindow(readyAt);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final reviewed = await ref.watch(reviewedGamesProvider.future);
  ref.watch(tagListProvider);
  final tagList = ref.read(tagListProvider.notifier);

  final records = await db.query(
    'weekly_review',
    where: 'userId = ?',
    whereArgs: [userId.value],
    orderBy: 'weekKey DESC',
  );
  final done = records.where((r) => r['weekKey'] == key).map(_recordOf).firstOrNull;
  final previous = records
      .where((r) => (r['weekKey']! as String).compareTo(key) < 0)
      .map(_recordOf)
      .firstOrNull;

  // The week's games, from lichess; none when offline.
  IList<_LichessGame> lichessGames = const IListConst([]);
  try {
    final list = await ref
        .read(gameRepositoryProvider)
        .getUserGames(userId, max: 50, since: window.from);
    lichessGames = <_LichessGame>[
      for (final (:game, :pov) in list)
        if (game.lastMoveAt.isBefore(window.to) &&
            game.status != GameStatus.aborted &&
            game.status != GameStatus.noStart)
          (
            id: game.id.value,
            opponent: switch (pov == Side.white ? game.black : game.white) {
              final player when player.user != null => player.user!.name,
              final player when player.aiLevel != null => 'Stockfish level ${player.aiLevel}',
              final player => player.name ?? 'Anonymous',
            },
            side: pov,
            result: game.winner == null
                ? (game.status == GameStatus.started ? null : GameResult.draw)
                : game.winner == pov
                ? GameResult.win
                : GameResult.loss,
            playedAt: game.lastMoveAt,
            lastFen: game.lastFen,
            lastMove: game.lastMove,
            timeControl: timeControlLabel(game.speed, game.clock),
          ),
    ].toIList();
  } catch (e) {
    _logger.fine('Could not get the games of the week: $e');
  }
  final gameIds = {for (final g in lichessGames) g.id};
  final cards = (await readTrainingCards(
    db,
    userId,
    kind: TrainingKind.mistake,
  )).where((card) => gameIds.contains(card.sourceId)).toList();
  final reviewedIds = {
    for (final g in reviewed) g.info.gameId.value,
    // Gone through to the end on the analysis board.
    for (final row in await db.query(
      'xp_event',
      columns: ['id'],
      where: "userId = ? AND id LIKE 'review:%'",
      whereArgs: [userId.value],
    ))
      (row['id']! as String).substring('review:'.length),
  };
  final taggedMoves = {
    for (final g in reviewed)
      for (final tag in g.tags) '${g.info.gameId.value}:${tag.ply}',
  };
  final games = [
    for (final g in lichessGames)
      (
        id: GameId(g.id),
        opponent: g.opponent,
        side: g.side,
        result: g.result,
        playedAt: g.playedAt,
        flagged: cards.where((card) => card.sourceId == g.id).length,
        reviewed: reviewedIds.contains(g.id),
        lastFen: g.lastFen,
        lastMove: g.lastMove,
        timeControl: g.timeControl,
      ),
  ]..sort(compareWeekGames);

  TagKind? kindOf(String id) => tagList.byId(id)?.kind;
  final focusOptions = focusOptionsOf(reviewed, window, kindOf: kindOf);
  final goodOptions = focusOptionsOf(reviewed, window, kindOf: kindOf, kind: TagKind.good);
  ({int thisWeek, int weekBefore})? focusCounts;
  IList<int> focusSeries = const IListConst([]);
  double? focusUsual;
  FocusCase? focusCase;
  if (previous?.focusTag case final focus?) {
    int count(InsightsRange r) => _casesIn(reviewed, focus, r).length;
    focusCounts = (thisWeek: count(window), weekBefore: count(previousRange(window)));
    InsightsRange weeksBack(int n) => (
      from: window.from.subtract(Duration(days: 7 * n)),
      to: window.to.subtract(Duration(days: 7 * n)),
    );
    focusSeries = [for (var n = 7; n >= 0; n--) count(weeksBack(n))].toIList();
    focusUsual = [for (var n = 1; n <= 4; n++) count(weeksBack(n))].reduce((a, b) => a + b) / 4;
    final cases = _casesIn(reviewed, focus, window)
      ..sort((a, b) => b.game.info.playedAt.compareTo(a.game.info.playedAt));
    if (cases.firstOrNull case (:final game, :final tag)?) {
      focusCase = (
        gameId: game.info.gameId,
        ply: tag.ply,
        san: tag.san,
        opponent: game.info.opponent,
        playedAt: game.info.playedAt,
      );
    }
  }
  final previousPlan = previous?.plan;
  final planProgress = previousPlan == null
      ? null
      : await planProgressOf(db, userId, previousPlan, window);
  final activeDays = {
    for (final g in lichessGames) '${g.playedAt.year}-${g.playedAt.month}-${g.playedAt.day}',
  }.length;

  return WeeklyReviewData(
    weekKey: key,
    window: window,
    done: done,
    previous: previous,
    games: games.toIList(),
    cardIds: cards.map((card) => card.id).toIList(),
    toTag: cards.where((card) {
      final move = mistakeCardMove(card);
      return move != null && !taggedMoves.contains('${move.gameId}:${move.ply}');
    }).length,
    focusOptions: focusOptions,
    focusCounts: focusCounts,
    goodOptions: goodOptions,
    focusSeries: focusSeries,
    focusUsual: focusUsual,
    focusCase: focusCase,
    planProgress: planProgress,
    activeDays: activeDays,
  );
}, name: 'WeeklyReviewProvider');

/// The user's current focus, rule and plan: those of their last weekly review.
typedef CurrentFocus = ({String? focusTag, String? rule, WeeklyPlan? plan, DateTime? since});

final currentFocusProvider = FutureProvider.autoDispose<CurrentFocus>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return (focusTag: null, rule: null, plan: null, since: null);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'weekly_review',
    where: 'userId = ?',
    whereArgs: [authUser.user.id.value],
    orderBy: 'weekKey DESC',
    limit: 1,
  );
  if (rows.isEmpty) return (focusTag: null, rule: null, plan: null, since: null);
  final record = _recordOf(rows.first);
  return (
    focusTag: record.focusTag,
    rule: record.rule,
    plan: record.plan,
    since: DateTime.parse(record.weekKey),
  );
}, name: 'CurrentFocusProvider');

/// How many weeks in a row the user finished their review, up to the latest of [past] (the latest
/// first).
int weeksInARow(IList<WeeklyReviewRecord> past) {
  if (past.isEmpty) return 0;
  var count = 1;
  for (var i = 1; i < past.length; i++) {
    final gap = DateTime.parse(past[i - 1].weekKey).difference(DateTime.parse(past[i].weekKey));
    if (gap.inDays > 8) break;
    count++;
  }
  return count;
}

/// The weekly reviews the user finished, the latest first.
final pastReviewsProvider = FutureProvider.autoDispose<IList<WeeklyReviewRecord>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'weekly_review',
    where: 'userId = ?',
    whereArgs: [authUser.user.id.value],
    orderBy: 'weekKey DESC',
  );
  return rows.map(_recordOf).toIList();
}, name: 'PastReviewsProvider');

/// Today's part of the week's plan: the focus's puzzles solved today against the plan's, and on a
/// redo day, the focus's positions (their cards) and whether a session was done today.
typedef PlanToday = ({
  String focusTag,
  int? puzzlesTarget,
  int puzzlesToday,
  bool redoDay,
  bool redoneToday,
  IList<String> focusCardIds,
});

/// Today's part of the plan of the last weekly review; null without a plan or a focus.
final planTodayProvider = FutureProvider.autoDispose<PlanToday?>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final current = await ref.watch(currentFocusProvider.future);
  final plan = current.plan;
  final focus = current.focusTag;
  if (plan == null || focus == null) return null;
  // Counted again as the user trains (the XP changes).
  ref.watch(progressionProvider);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final rows = await db.query(
    'xp_event',
    columns: ['source'],
    where: "userId = ? AND source IN ('puzzle', 'training') AND createdAt >= ?",
    whereArgs: [authUser.user.id.value, today.millisecondsSinceEpoch],
  );
  final games = await ref.watch(reviewedGamesProvider.future);
  final focusMoves = {
    for (final g in games)
      for (final tag in g.tags)
        if (tag.tagId == focus) '${g.info.gameId.value}:${tag.ply}',
  };
  final cards = await readTrainingCards(db, authUser.user.id, kind: TrainingKind.mistake);
  return (
    focusTag: focus,
    puzzlesTarget: plan.puzzlesPerDay,
    puzzlesToday: rows.where((r) => r['source'] == 'puzzle').length,
    redoDay: plan.redoDays.contains(now.weekday),
    redoneToday: rows.any((r) => r['source'] == 'training'),
    focusCardIds: [
      for (final card in cards)
        if (mistakeCardMove(card) case final move?
            when focusMoves.contains('${move.gameId}:${move.ply}'))
          card.id,
    ].toIList(),
  );
}, name: 'PlanTodayProvider');

/// The midweek check-in: the focus so far this week against its usual pace, how the plan is going,
/// and the week's cases so far.
typedef CheckIn = ({
  String focusTag,
  int soFar,

  /// The focus's moves usually tagged by now in a week (its weekly average, for the days gone).
  double usualByNow,
  PlanProgress? plan,
  IList<FocusCase> cases,
});

/// The midweek check-in of the current focus; null without a focus.
final checkInProvider = FutureProvider.autoDispose<CheckIn?>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final current = await ref.watch(currentFocusProvider.future);
  final focus = current.focusTag;
  final since = current.since;
  if (focus == null || since == null) return null;
  final now = DateTime.now();
  final games = await ref.watch(reviewedGamesProvider.future);
  final cases = _casesIn(games, focus, (from: since, to: now))
    ..sort((a, b) => b.game.info.playedAt.compareTo(a.game.info.playedAt));
  final before = (from: since.subtract(const Duration(days: 28)), to: since);
  final weekly = _casesIn(games, focus, before).length / 4;
  final daysGone = now.difference(since).inHours / 24;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final plan = current.plan;
  return (
    focusTag: focus,
    soFar: cases.length,
    usualByNow: weekly * (daysGone / 7).clamp(0.0, 1.0),
    plan: plan == null
        ? null
        : await planProgressOf(db, authUser.user.id, plan, (from: since, to: now)),
    cases: [
      for (final (:game, :tag) in cases)
        (
          gameId: game.info.gameId,
          ply: tag.ply,
          san: tag.san,
          opponent: game.info.opponent,
          playedAt: game.info.playedAt,
        ),
    ].toIList(),
  );
}, name: 'CheckInProvider');

/// What the weekly review screen does.
final weeklyReviewActionsProvider = Provider<WeeklyReviewActions>(
  WeeklyReviewActions.new,
  name: 'WeeklyReviewActionsProvider',
);

class WeeklyReviewActions(final Ref ref) {
  /// Where the cards [ids] stand (their right answers in a row, and their misses), to tell after a
  /// session which were answered right.
  Future<Map<String, ({int reps, int lapses})>> cardStates(Iterable<String> ids) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return const {};
    final db = await ref.read(knightlyDatabaseProvider.future);
    final wanted = ids.toSet();
    return {
      for (final card in await readTrainingCards(db, authUser.user.id))
        if (wanted.contains(card.id)) card.id: (reps: card.reps, lapses: card.lapses),
    };
  }

  /// Finishes the weekly review of [weekKey]: saves the focus and rule chosen, and gives its XP
  /// once (it counts as today's review).
  Future<void> finish({
    required String weekKey,
    required String? focusTag,
    required String? rule,
    required RuleKept? ruleKept,
    WeeklyPlan? plan,
    ({int gamesReviewed, int cardsDone, int cardsRight, int tagged}) summary = (
      gamesReviewed: 0,
      cardsDone: 0,
      cardsRight: 0,
      tagged: 0,
    ),
  }) => _finishWeeklyReview(
    ref,
    weekKey: weekKey,
    focusTag: focusTag,
    rule: rule,
    ruleKept: ruleKept,
    plan: plan,
    summary: summary,
  );
}

Future<void> _finishWeeklyReview(
  Ref ref, {
  required String weekKey,
  required String? focusTag,
  required String? rule,
  required RuleKept? ruleKept,
  required WeeklyPlan? plan,
  required ({int gamesReviewed, int cardsDone, int cardsRight, int tagged}) summary,
}) async {
  final authUser = ref.read(authControllerProvider);
  if (authUser == null) return;
  final userId = authUser.user.id.value;
  final progression = ref.read(progressionProvider.notifier);
  final db = await ref.read(knightlyDatabaseProvider.future);
  final now = DateTime.now().millisecondsSinceEpoch;
  await db.transaction((txn) async {
    await txn.insert('weekly_review', {
      'weekKey': weekKey,
      'userId': userId,
      'focusTag': focusTag,
      'rule': rule?.trim().isEmpty ?? true ? null : rule!.trim(),
      'ruleKept': ruleKept?.name,
      'doneAt': now,
      'plan': plan == null ? null : encodeWeeklyPlan(plan),
      'gamesReviewed': summary.gamesReviewed,
      'cardsDone': summary.cardsDone,
      'cardsRight': summary.cardsRight,
      'tagged': summary.tagged,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await txn.insert('xp_event', {
      'id': 'weekly:$weekKey',
      'userId': userId,
      'source': 'review',
      'xp': kWeeklyReviewXp,
      'discipline': Discipline.analysis.name,
      'createdAt': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  });
  // Saved: the review shows as done at once, and the XP follow. A failure to count them doesn't
  // undo the review (the next recount gives them).
  ref.invalidate(weeklyReviewProvider);
  ref.invalidate(currentFocusProvider);
  ref.invalidate(pastReviewsProvider);
  try {
    await progression.recalculate();
  } catch (e, st) {
    _logger.warning('Could not count the XP of the weekly review', e, st);
  }
}

const _kWeeklyNoticeDismissedKey = 'knightly.weeklyReviewNoticeDismissed';

/// Whether the Home notice of the weekly review of [weekKey] was dismissed.
bool isWeeklyReviewNoticeDismissed(String weekKey) =>
    LichessBinding.instance.sharedPreferences.getString(_kWeeklyNoticeDismissedKey) == weekKey;

/// Dismisses the Home notice of the weekly review of [weekKey].
Future<void> dismissWeeklyReviewNotice(String weekKey) =>
    LichessBinding.instance.sharedPreferences.setString(_kWeeklyNoticeDismissedKey, weekKey);

/// A weekly review in a month's report: the focus chosen, its moves in the week before (start) and
/// in the week it was the focus (end), and how well the rule chosen was kept (said in the next
/// review).
typedef MonthWeek = ({String weekKey, String? focusTag, int start, int end, RuleKept? ruleKept});

/// Counts [tagId]'s tagged moves in [range].
int _tagMovesIn(Iterable<ReviewedGame> games, String tagId, InsightsRange range) => [
  for (final g in games)
    if (!g.info.playedAt.isBefore(range.from) && g.info.playedAt.isBefore(range.to))
      for (final tag in g.tags)
        if (tag.tagId == tagId) tag,
].length;

/// The month's weekly reviews ([MonthWeek]), and how many of the month's tagged moves have the
/// user's note.
final monthWeeksProvider = FutureProvider.autoDispose
    .family<({IList<MonthWeek> weeks, int tagged, int noted}), ({int year, int month})>((
      Ref ref,
      ({int year, int month}) month,
    ) async {
      final authUser = ref.watch(authControllerProvider);
      if (authUser == null) return (weeks: const IListConst<MonthWeek>([]), tagged: 0, noted: 0);
      final db = await ref.watch(knightlyDatabaseProvider.future);
      final games = await ref.watch(reviewedGamesProvider.future);
      final start = DateTime(month.year, month.month);
      final end = DateTime(month.year, month.month + 1);
      final rows = (await db.query(
        'weekly_review',
        where: 'userId = ?',
        whereArgs: [authUser.user.id.value],
        orderBy: 'weekKey',
      )).map(_recordOf).toList();
      final weeks = <MonthWeek>[];
      for (final (i, row) in rows.indexed) {
        final readyAt = DateTime.parse(row.weekKey);
        if (readyAt.isBefore(start) || !readyAt.isBefore(end)) continue;
        final focus = row.focusTag;
        weeks.add((
          weekKey: row.weekKey,
          focusTag: focus,
          start: focus == null ? 0 : _tagMovesIn(games, focus, weekWindow(readyAt)),
          end: focus == null
              ? 0
              : _tagMovesIn(games, focus, (
                  from: readyAt,
                  to: readyAt.add(const Duration(days: 7)),
                )),
          ruleKept: i + 1 < rows.length ? rows[i + 1].ruleKept : null,
        ));
      }
      // The month's tagged moves, and those with a note.
      final inMonth = [
        for (final g in games)
          if (!g.info.playedAt.isBefore(start) && g.info.playedAt.isBefore(end)) g,
      ];
      final noted = <String>{};
      for (final row in await db.query('move_comment', columns: ['gameId', 'moves'])) {
        final moves = (row['moves']! as String).trim();
        if (moves.isNotEmpty) noted.add('${row['gameId']}:${moves.split(' ').length}');
      }
      final tagged = {
        for (final g in inMonth)
          for (final tag in g.tags) '${g.info.gameId.value}:${tag.ply}',
      };
      return (
        weeks: weeks.toIList(),
        tagged: tagged.length,
        noted: tagged.where(noted.contains).length,
      );
    }, name: 'MonthWeeksProvider');
