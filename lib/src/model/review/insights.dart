import 'package:collection/collection.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_insights.dart' show kTimeTroubleTagId;
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A period of the insights: from [from] (included) to [to] (excluded).
typedef InsightsRange = ({DateTime from, DateTime to});

/// The periods offered by the insights.
enum InsightsPeriod(final String label, final int? days) {
  week('7 days', 7),
  month('30 days', 30),
  quarter('90 days', 90),
  custom('Custom', null),
}

/// The [days] days up to and including today, at [now].
InsightsRange lastDays(int days, DateTime now) {
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  return (from: DateTime(now.year, now.month, now.day - days + 1), to: tomorrow);
}

/// The period of the same length just before [range].
InsightsRange previousRange(InsightsRange range) {
  final length = range.to.difference(range.from);
  return (from: range.from.subtract(length), to: range.from);
}

/// Where in a game a move is, by its move number: the opening to move 12, the endgame from move 36.
enum GamePhase(final String label) {
  opening('Opening'),
  middlegame('Middlegame'),
  endgame('Endgame'),
}

GamePhase phaseOfPly(int ply) {
  final move = (ply + 1) ~/ 2;
  return move <= 12
      ? GamePhase.opening
      : move <= 35
      ? GamePhase.middlegame
      : GamePhase.endgame;
}

/// A tag as a pattern over a period: its tagged moves (the cases) and how it changes.
@immutable
class const PatternStat({
  required final String tagId,

  /// The tagged moves in the period.
  required final int moves,

  /// The games with the tag in the period.
  required final int games,

  /// The tagged moves in the period before, as long.
  required final int previousMoves,

  /// The tagged moves of each of the last 8 weeks up to the end of the period, oldest first.
  required final IList<int> weekly,

  /// How many of the period's tagged moves have the user's note.
  required final int notes,

  /// When it last happened (the game's date).
  required final DateTime? last,

  /// The games lost among [games].
  required final int lostGames,

  /// The games won among [games].
  final int wonGames = 0,

  /// The games drawn among [games].
  final int drawnGames = 0,

  /// The phase most of its moves are in.
  required final GamePhase? mainPhase,
});

/// A fact linking the tags to the results.
typedef InsightFact = ({String title, String detail});

/// What the user's reviewed games of a period say.
@immutable
class const InsightsData({
  /// The games played in the period (synced from lichess).
  required final int gamesPlayed,

  /// The games reviewed (tagged or judged) in the period.
  required final IList<ReviewedGame> games,

  /// The mistake tags as patterns, the most frequent first.
  required final IList<PatternStat> mistakes,

  /// The good tags as patterns, the most frequent first.
  required final IList<PatternStat> good,

  /// The mistake tags of the period by phase.
  required final IMap<GamePhase, int> phases,

  /// Up to three facts linking the tags and game tags to the results.
  required final IList<InsightFact> facts,

  /// The results of the period's reviewed games, by game id.
  required final IMap<String, GameResult> results,
}) {
  /// The pattern the headline is about: the most frequent mistake tag.
  PatternStat? get headline => mistakes.firstOrNull;

  /// The games of the period a pattern is counted against: the games played, or the reviewed ones
  /// when more were reviewed than synced.
  int get gamesCounted => gamesPlayed > games.length ? gamesPlayed : games.length;
}

/// "in 6 of 14 games": how many of the [total] games a tag was in.
String inGamesOf(int games, int total) => 'in $games of $total ${total == 1 ? 'game' : 'games'}';

/// Computes the [InsightsData] of [range] from the user's reviewed [games], the [results] of their
/// synced games (by game id, with the date they ended), and the plies of the moves with the user's
/// note ([notedPlies], by game id).
InsightsData computeInsights({
  required InsightsRange range,
  required Iterable<ReviewedGame> games,
  required Map<String, ({GameResult result, DateTime finishedAt})> results,
  required Map<String, Set<int>> notedPlies,
  required TagKind? Function(String tagId) kindOf,
  required String Function(String tagId) labelOf,
}) {
  bool inRange(DateTime date, InsightsRange r) => !date.isBefore(r.from) && date.isBefore(r.to);
  final previous = previousRange(range);
  final inPeriod = games.where((game) => inRange(game.info.playedAt, range)).toList();
  final inPrevious = games.where((game) => inRange(game.info.playedAt, previous)).toList();
  // The 8 weeks up to the end of the period.
  final weeks = [
    for (var i = 7; i >= 0; i--)
      (
        from: range.to.subtract(Duration(days: 7 * (i + 1))),
        to: range.to.subtract(Duration(days: 7 * i)),
      ),
  ];

  PatternStat stat(String tagId) {
    final periodMoves = [
      for (final game in inPeriod)
        for (final tag in game.tags)
          if (tag.tagId == tagId) (game: game, tag: tag),
    ];
    final gameIds = {for (final m in periodMoves) m.game.info.gameId.value};
    final phases = periodMoves.map((m) => phaseOfPly(m.tag.ply)).toList();
    final mainPhase = GamePhase.values
        .map((phase) => (phase: phase, n: phases.where((p) => p == phase).length))
        .where((e) => e.n > 0)
        .sorted((a, b) => b.n.compareTo(a.n))
        .firstOrNull
        ?.phase;
    return PatternStat(
      tagId: tagId,
      moves: periodMoves.length,
      games: gameIds.length,
      previousMoves: [
        for (final game in inPrevious)
          for (final tag in game.tags)
            if (tag.tagId == tagId) tag,
      ].length,
      weekly: [
        for (final week in weeks)
          [
            for (final game in games)
              if (inRange(game.info.playedAt, week))
                for (final tag in game.tags)
                  if (tag.tagId == tagId) tag,
          ].length,
      ].toIList(),
      notes: periodMoves
          .where((m) => notedPlies[m.game.info.gameId.value]?.contains(m.tag.ply) ?? false)
          .length,
      last: periodMoves.map((m) => m.game.info.playedAt).maxOrNull,
      lostGames: gameIds.where((id) => results[id]?.result == GameResult.loss).length,
      wonGames: gameIds.where((id) => results[id]?.result == GameResult.win).length,
      drawnGames: gameIds.where((id) => results[id]?.result == GameResult.draw).length,
      mainPhase: mainPhase,
    );
  }

  final tagIds = {
    for (final game in inPeriod)
      for (final tag in game.tags) tag.tagId,
  };
  List<PatternStat> patterns(TagKind kind) =>
      [
        for (final id in tagIds)
          if (kindOf(id) == kind) stat(id),
      ]..sort((a, b) {
        final byMoves = b.moves.compareTo(a.moves);
        return byMoves != 0
            ? byMoves
            : (b.moves - b.previousMoves).compareTo(a.moves - a.previousMoves);
      });

  final phases = {
    for (final phase in GamePhase.values)
      phase: [
        for (final game in inPeriod)
          for (final tag in game.tags)
            if (kindOf(tag.tagId) == TagKind.mistake && phaseOfPly(tag.ply) == phase) tag,
      ].length,
  };

  final mistakes = patterns(TagKind.mistake);
  final gameResults = {
    for (final game in inPeriod)
      if (results[game.info.gameId.value] case final r?) game.info.gameId.value: r.result,
  };
  final facts = <InsightFact>[];
  String pct(int n, int of) => of == 0 ? '0 %' : '${(100 * n / of).round()} %';
  // Time trouble against the rest.
  final withTime = inPeriod.where((g) => g.tags.any((t) => t.tagId == kTimeTroubleTagId)).toList();
  final withoutTime = inPeriod.where((g) => !withTime.contains(g)).toList();
  int wins(Iterable<ReviewedGame> list) =>
      list.where((g) => gameResults[g.info.gameId.value] == GameResult.win).length;
  if (withTime.length >= 3) {
    facts.add((
      title: 'Time trouble: you won ${wins(withTime)} of ${withTime.length}.',
      detail: '${pct(wins(withoutTime), withoutTime.length)} of the games without it.',
    ));
  }
  // The mistake tag in most losses.
  final inLosses = mistakes
      .where((p) => p.lostGames >= 2)
      .sorted((a, b) => b.lostGames.compareTo(a.lostGames));
  if (inLosses.firstOrNull case final top?) {
    facts.add((
      title: '${labelOf(top.tagId)} was in ${top.lostGames} of your losses.',
      detail: 'Of the ${top.games} games where you tagged it.',
    ));
  }
  // The user's own verdict.
  final strong = inPeriod.where((g) => g.verdicts.contains(kStrongGameTagId)).toList();
  if (strong.isNotEmpty) {
    final won = wins(strong);
    facts.add((
      title: 'Strong games: ${strong.length}, ${won == strong.length ? 'all won' : '$won won'}.',
      detail:
          'Your verdict. Mistake tags in them: '
          '${strong.expand((g) => g.tags).where((t) => kindOf(t.tagId) == TagKind.mistake).length}.',
    ));
  }

  return InsightsData(
    gamesPlayed: results.values.where((r) => inRange(r.finishedAt, range)).length,
    games: inPeriod.toIList(),
    mistakes: mistakes.toIList(),
    good: patterns(TagKind.good).toIList(),
    phases: phases.toIMap(),
    facts: facts.take(3).toIList(),
    results: gameResults.toIMap(),
  );
}

/// The insights of [range] for the signed in user; null when signed out.
final insightsProvider = FutureProvider.autoDispose.family<InsightsData?, InsightsRange>((
  Ref ref,
  InsightsRange range,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return null;
  final userId = authUser.user.id.value;
  final games = await ref.watch(reviewedGamesProvider.future);
  ref.watch(tagListProvider);
  final tagList = ref.read(tagListProvider.notifier);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final results = {
    for (final row in await db.query('game_record', where: 'userId = ?', whereArgs: [userId]))
      row['id']! as String: (
        result: GameResult.values.byName(row['result']! as String),
        finishedAt: DateTime.fromMillisecondsSinceEpoch(row['finishedAt']! as int),
      ),
  };
  final ids = {for (final game in games) game.info.gameId.value};
  final notedPlies = <String, Set<int>>{};
  for (final row in await db.query('move_comment', columns: ['gameId', 'moves'])) {
    final gameId = row['gameId']! as String;
    if (!ids.contains(gameId)) continue;
    final moves = (row['moves']! as String).trim();
    if (moves.isEmpty) continue;
    notedPlies.putIfAbsent(gameId, () => {}).add(moves.split(' ').length);
  }
  return computeInsights(
    range: range,
    games: games,
    results: results,
    notedPlies: notedPlies,
    kindOf: (id) => tagList.byId(id)?.kind,
    labelOf: (id) => tagList.byId(id)?.label ?? id,
  );
}, name: 'InsightsProvider');

/// The mistakes the analysis found in the user's games (the mistake cards) on moves they haven't
/// tagged: the "To tag" queue, the most recent first.
final movesToTagProvider = FutureProvider.autoDispose<IList<TrainingCard>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final games = await ref.watch(reviewedGamesProvider.future);
  final tagged = {
    for (final game in games)
      for (final tag in game.tags) '${game.info.gameId.value}:${tag.ply}',
  };
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final cards = await readTrainingCards(db, authUser.user.id, kind: TrainingKind.mistake);
  return [
    for (final card in cards)
      // The card's id is "mistake:{game}:{index of the move}": the move's ply is one more.
      if (mistakeCardMove(card) case final move?
          when !tagged.contains('${move.gameId}:${move.ply}'))
        card,
  ].reversed.toIList();
}, name: 'MovesToTagProvider');

/// The game and the ply of the move of a mistake card, from its id; null for another card.
({String gameId, int ply})? mistakeCardMove(TrainingCard card) {
  final parts = card.id.split(':');
  if (parts.length != 3 || parts[0] != 'mistake') return null;
  final index = int.tryParse(parts[2]);
  return index == null ? null : (gameId: parts[1], ply: index + 1);
}

/// The user's description of each pattern (by tag id), in their own words.
final patternNotesProvider =
    AsyncNotifierProvider.autoDispose<PatternNotesNotifier, IMap<String, String>>(
      PatternNotesNotifier.new,
      name: 'PatternNotesProvider',
    );

class PatternNotesNotifier() extends AsyncNotifier<IMap<String, String>> {
  @override
  Future<IMap<String, String>> build() async {
    final authUser = ref.watch(authControllerProvider);
    if (authUser == null) return const IMapConst({});
    final db = await ref.watch(knightlyDatabaseProvider.future);
    final rows = await db.query(
      'pattern_note',
      where: 'userId = ?',
      whereArgs: [authUser.user.id.value],
    );
    return {for (final row in rows) row['tagId']! as String: row['text']! as String}.toIMap();
  }

  /// Saves the description of the pattern [tagId]; an empty one removes it.
  Future<void> save(String tagId, String text) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      await db.delete(
        'pattern_note',
        where: 'tagId = ? AND userId = ?',
        whereArgs: [tagId, authUser.user.id.value],
      );
    } else {
      await db.insert('pattern_note', {
        'tagId': tagId,
        'userId': authUser.user.id.value,
        'text': trimmed,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    final current = state.value ?? const IMapConst<String, String>({});
    state = AsyncData(trimmed.isEmpty ? current.remove(tagId) : current.add(tagId, trimmed));
  }
}

/// The headline about a pattern: "Missed tactic keeps coming back." when it grew since the period
/// before, "… is fading." when it dropped, "… is your most frequent pattern." otherwise.
String patternHeadline(String label, PatternStat stat) => stat.moves > stat.previousMoves
    ? '$label keeps coming back.'
    : stat.moves < stat.previousMoves
    ? '$label is fading.'
    : '$label is your most frequent pattern.';

/// The games of the Games tab of the insights to show.
sealed class const GamesFilter();

/// Every reviewed game.
class const AllGames() extends GamesFilter;

/// The games with moves the analysis flagged and the user hasn't tagged.
class const GamesToTag() extends GamesFilter;

/// The games with the game tag [tagId].
class const GamesWithVerdict(final String tagId) extends GamesFilter {
  @override
  bool operator ==(Object other) => other is GamesWithVerdict && other.tagId == tagId;

  @override
  int get hashCode => tagId.hashCode;
}

/// Whether [game] passes [filter]; [toTag] is how many of its flagged moves have no tag.
bool gamePasses(GamesFilter filter, ReviewedGame game, {required int toTag}) => switch (filter) {
  AllGames() => true,
  GamesToTag() => toTag > 0,
  GamesWithVerdict(:final tagId) => game.verdicts.contains(tagId),
};
