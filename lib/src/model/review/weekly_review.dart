import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/game/game_status.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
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

/// A weekly review the user finished: what they chose for the next week.
typedef WeeklyReviewRecord = ({
  String weekKey,
  String? focusTag,
  String? rule,

  /// How well they kept the rule of the week before.
  RuleKept? ruleKept,
  DateTime doneAt,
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

  /// Whether the user reviewed it (tagged, judged or noted).
  bool reviewed,
});

/// A mistake tag as a focus for the next week: this week's moves against the 4 weeks before.
typedef FocusOption = ({String tagId, int thisWeek, double usual, GamePhase? phase});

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

  /// The lessons learned of the week's games.
  required final IList<String> lessons,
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

/// The order of the games to review: losses first, then draws, then wins, each the most flagged
/// first.
int compareWeekGames(WeekGame a, WeekGame b) {
  int rank(GameResult? result) => switch (result) {
    GameResult.loss => 0,
    GameResult.draw => 1,
    GameResult.win => 2,
    null => 3,
  };
  final byResult = rank(a.result).compareTo(rank(b.result));
  return byResult != 0 ? byResult : b.flagged.compareTo(a.flagged);
}

/// The mistake tags of [games] as focus options for the week [window]: their moves this week
/// against their weekly average over the 4 weeks before.
IList<FocusOption> focusOptionsOf(
  Iterable<ReviewedGame> games,
  InsightsRange window, {
  required TagKind? Function(String tagId) kindOf,
}) {
  bool inRange(DateTime date, InsightsRange r) => !date.isBefore(r.from) && date.isBefore(r.to);
  final before = (from: window.from.subtract(const Duration(days: 28)), to: window.from);
  final ids = {
    for (final game in games)
      if (inRange(game.info.playedAt, window) || inRange(game.info.playedAt, before))
        for (final tag in game.tags)
          if (kindOf(tag.tagId) == TagKind.mistake) tag.tagId,
  };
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
);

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
  final reviewedIds = {for (final g in reviewed) g.info.gameId.value};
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
      ),
  ]..sort(compareWeekGames);

  TagKind? kindOf(String id) => tagList.byId(id)?.kind;
  final focusOptions = focusOptionsOf(reviewed, window, kindOf: kindOf);
  ({int thisWeek, int weekBefore})? focusCounts;
  if (previous?.focusTag case final focus?) {
    int count(InsightsRange r) => [
      for (final g in reviewed)
        if (!g.info.playedAt.isBefore(r.from) && g.info.playedAt.isBefore(r.to))
          for (final tag in g.tags)
            if (tag.tagId == focus) tag,
    ].length;
    focusCounts = (thisWeek: count(window), weekBefore: count(previousRange(window)));
  }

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
    lessons: [
      for (final g in reviewed)
        if (g.note.isNotEmpty &&
            !g.info.playedAt.isBefore(window.from) &&
            g.info.playedAt.isBefore(window.to))
          g.note,
    ].toIList(),
  );
}, name: 'WeeklyReviewProvider');

/// The user's current focus and rule: those of their last weekly review.
final currentFocusProvider = FutureProvider.autoDispose<({String? focusTag, String? rule})>((
  Ref ref,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return (focusTag: null, rule: null);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'weekly_review',
    where: 'userId = ?',
    whereArgs: [authUser.user.id.value],
    orderBy: 'weekKey DESC',
    limit: 1,
  );
  return rows.isEmpty
      ? (focusTag: null, rule: null)
      : (focusTag: rows.first['focusTag'] as String?, rule: rows.first['rule'] as String?);
}, name: 'CurrentFocusProvider');

/// What the weekly review screen does.
final weeklyReviewActionsProvider = Provider<WeeklyReviewActions>(
  WeeklyReviewActions.new,
  name: 'WeeklyReviewActionsProvider',
);

class WeeklyReviewActions(final Ref ref) {
  /// Finishes the weekly review of [weekKey]: saves the focus and rule chosen, and gives its XP
  /// once (it counts as today's review).
  Future<void> finish({
    required String weekKey,
    required String? focusTag,
    required String? rule,
    required RuleKept? ruleKept,
  }) => _finishWeeklyReview(
    ref,
    weekKey: weekKey,
    focusTag: focusTag,
    rule: rule,
    ruleKept: ruleKept,
  );
}

Future<void> _finishWeeklyReview(
  Ref ref, {
  required String weekKey,
  required String? focusTag,
  required String? rule,
  required RuleKept? ruleKept,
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
  await progression.recalculate();
  ref.invalidate(weeklyReviewProvider);
  ref.invalidate(currentFocusProvider);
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
