import 'dart:convert';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';
import 'package:lichess_mobile/src/model/maia/maia.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('MaiaComparison');

/// A move of the user compared with players at their rating: whether they played the engine's best
/// move ([found]), and how likely a player at their rating was to play it ([expected], Maia's
/// probability).
typedef MaiaMove = ({
  String gameId,
  int ply,
  bool found,
  double expected,

  /// The user's rating in the game (what Maia was given, within its range).
  int rating,
  String san,
  String opponent,
  DateTime playedAt,

  /// The chance of the best move at each rating of [kMaiaLadder] (players of that rating against
  /// each other): the fixed yardstick of the move level. Null for a move compared before it was
  /// kept.
  IList<double>? ladder,
});

/// The ratings of the move level's yardstick: always the same, so that months compare.
const kMaiaLadder = [800, 1000, 1200, 1400, 1600, 1800, 2000, 2200, 2400];

/// A move level needs at least this many moves.
const kMaiaLevelMinMoves = 100;

/// The version of a compared game: 2 since the moves keep the ladder.
const _kComparisonVersion = 2;

/// The move level of [moves]: the rating at which players find the best move as often as the user
/// did in these positions, between the rungs of [kMaiaLadder]; [below] or [above] it when outside.
/// Null with fewer than [kMaiaLevelMinMoves] moves with a ladder.
({int rating, bool below, bool above})? moveLevelOf(Iterable<MaiaMove> moves) {
  final withLadder = moves.where((m) => m.ladder != null).toList();
  if (withLadder.length < kMaiaLevelMinMoves) return null;
  final found = withLadder.where((m) => m.found).length / withLadder.length;
  // The expected rate at each rung, made non-decreasing (stronger players find more).
  final expected = <double>[];
  for (var k = 0; k < kMaiaLadder.length; k++) {
    final mean = withLadder.map((m) => m.ladder![k]).average;
    expected.add(expected.isEmpty ? mean : math.max(expected.last, mean));
  }
  if (found <= expected.first) return (rating: kMaiaLadder.first, below: true, above: false);
  if (found >= expected.last) return (rating: kMaiaLadder.last, below: false, above: true);
  for (var k = 0; k + 1 < kMaiaLadder.length; k++) {
    if (found <= expected[k + 1]) {
      final span = expected[k + 1] - expected[k];
      final t = span == 0 ? 0.0 : (found - expected[k]) / span;
      final rating = kMaiaLadder[k] + t * (kMaiaLadder[k + 1] - kMaiaLadder[k]);
      return (rating: (rating / 10).round() * 10, below: false, above: false);
    }
  }
  return (rating: kMaiaLadder.last, below: false, above: true);
}

/// Fewer moves than this say too little for the comparison.
const kMaiaMinMoves = 20;

/// A position "players at your rating" rarely solve: fewer than 1 in 5 find the best move.
const kMaiaHardThreshold = 0.2;

/// A game, as the comparison reads it from lichess's export.
typedef MaiaGame = ({
  String id,
  List<String> sans,
  Side side,
  int rating,
  int opponentRating,
  String opponent,
  DateTime playedAt,
});

/// The game of [userId] in [json] (lichess's game export, with moves), or null: a variant, a game
/// from a set position, or one without both ratings.
MaiaGame? maiaGameFromJson(Map<String, dynamic> json, String userId) {
  if (json['variant'] != 'standard' || json['initialFen'] != null) return null;
  final players = json['players'] as Map<String, dynamic>?;
  final white = players?['white'] as Map<String, dynamic>?;
  final black = players?['black'] as Map<String, dynamic>?;
  if (white == null || black == null) return null;
  String? idOf(Map<String, dynamic> p) => (p['user'] as Map<String, dynamic>?)?['id'] as String?;
  final side = idOf(white) == userId
      ? Side.white
      : idOf(black) == userId
      ? Side.black
      : null;
  if (side == null) return null;
  final me = side == Side.white ? white : black;
  final them = side == Side.white ? black : white;
  final rating = me['rating'] as int?;
  final opponentRating = them['rating'] as int?;
  if (rating == null || opponentRating == null) return null;
  final opponentUser = them['user'] as Map<String, dynamic>?;
  return (
    id: json['id'] as String,
    sans: (json['moves'] as String? ?? '').split(' ').where((m) => m.isNotEmpty).toList(),
    side: side,
    rating: rating,
    opponentRating: opponentRating,
    opponent:
        opponentUser?['name'] as String? ??
        (them['aiLevel'] != null ? 'Stockfish level ${them['aiLevel']}' : 'Anonymous'),
    playedAt: DateTime.fromMillisecondsSinceEpoch(
      json['lastMoveAt'] as int? ?? json['createdAt'] as int,
    ),
  );
}

/// The user's moves of [game] compared with players at their rating: for each position where it's
/// their move, with the engine's best move known ([evals], the saved analysis) and a choice to
/// make (more than one legal move).
Future<List<MaiaMove>> compareGame(
  MaiaGame game,
  List<PositionEval?> evals,
  MaiaPredictor predictor,
) async {
  final moves = <MaiaMove>[];
  Position position = Chess.initial;
  for (final (i, san) in game.sans.indexed) {
    final move = position.parseSan(san);
    if (move == null) break;
    final best = i < evals.length ? evals[i]?.pv.firstOrNull : null;
    if (position.turn == game.side &&
        best != null &&
        move is NormalMove &&
        standardLegalMoves(position).length > 1) {
      // One run: the user's ratings, then each rung of the ladder.
      final predictions = await predictor.predict(position, [
        (self: game.rating, opponent: game.opponentRating),
        for (final rating in kMaiaLadder) (self: rating, opponent: rating),
      ]);
      final probabilities = predictions.first;
      moves.add((
        gameId: game.id,
        ply: i + 1,
        found: standardUci(position, move) == best,
        expected: probabilities[best] ?? 0,
        rating: game.rating.clamp(kMaiaMinRating, kMaiaMaxRating),
        san: san,
        opponent: game.opponent,
        playedAt: game.playedAt,
        ladder: [for (final p in predictions.skip(1)) p[best] ?? 0.0].toIList(),
      ));
    }
    position = position.playUnchecked(move);
  }
  return moves;
}

/// The comparison of a month: how often the user found the best move, against how often players
/// at their rating do in the same positions.
@immutable
class const MaiaMonth({
  required final IList<MaiaMove> moves,

  /// The month's analysed games, and how many were compared.
  required final int analysedGames,
  required final int comparedGames,
}) {
  bool get enough => moves.length >= kMaiaMinMoves;

  /// The share of the moves where the user played the best move.
  double get foundRate => moves.isEmpty ? 0 : moves.where((m) => m.found).length / moves.length;

  /// The share expected from players at their rating (Maia's mean probability of the best move).
  double get expectedRate => moves.isEmpty ? 0 : moves.map((m) => m.expected).average;

  /// How many points more often than players at their rating (negative: less often).
  int get edge => ((foundRate - expectedRate) * 100).round();

  /// The rating the comparison is about, rounded to 10.
  int get rating => moves.isEmpty ? 0 : (moves.map((m) => m.rating).average / 10).round() * 10;

  /// The positions they solved that players at their rating rarely do, the rarest first.
  IList<MaiaMove> get hardestSolved => moves
      .where((m) => m.found && m.expected < kMaiaHardThreshold)
      .sortedBy<num>((m) => m.expected)
      .take(3)
      .toIList();

  int get gamesToCompare => analysedGames - comparedGames;

  /// The move level of the month (see [moveLevelOf]).
  ({int rating, bool below, bool above})? get moveLevel => moveLevelOf(moves);
}

/// The comparison of the month starting at [start] (until [end]), for the signed in user.
final maiaMonthProvider = FutureProvider.autoDispose
    .family<MaiaMonth?, ({DateTime start, DateTime end})>((
      Ref ref,
      ({DateTime start, DateTime end}) month,
    ) async {
      final authUser = ref.watch(authControllerProvider);
      if (authUser == null) return null;
      final userId = authUser.user.id.value;
      final db = await ref.watch(knightlyDatabaseProvider.future);
      final from = month.start.millisecondsSinceEpoch;
      final to = month.end.millisecondsSinceEpoch;
      final rows = await db.query(
        'maia_move',
        where: 'userId = ? AND playedAt >= ? AND playedAt < ?',
        whereArgs: [userId, from, to],
      );
      final analysed = await _analysedGameIds(db, userId, month.start, month.end);
      final compared = {
        for (final row in await db.query(
          'maia_game',
          columns: ['gameId'],
          where: 'userId = ? AND version >= ?',
          whereArgs: [userId, _kComparisonVersion],
        ))
          row['gameId']! as String,
      };
      return MaiaMonth(
        moves: [
          for (final row in rows)
            (
              gameId: row['gameId']! as String,
              ply: row['ply']! as int,
              found: row['found'] == 1,
              expected: (row['expected']! as num).toDouble(),
              rating: row['rating']! as int,
              san: row['san']! as String,
              opponent: row['opponent']! as String,
              playedAt: DateTime.fromMillisecondsSinceEpoch(row['playedAt']! as int),
              ladder: switch (row['ladder']) {
                final String json => [
                  for (final v in jsonDecode(json) as List<dynamic>) (v as num).toDouble(),
                ].toIList(),
                _ => null,
              },
            ),
        ].toIList(),
        analysedGames: analysed.length,
        comparedGames: analysed.where(compared.contains).length,
      );
    }, name: 'MaiaMonthProvider');

/// The user's games finished in the month with a saved analysis.
Future<List<String>> _analysedGameIds(
  Database db,
  String userId,
  DateTime start,
  DateTime end,
) async => [
  for (final row in await db.rawQuery(
    'SELECT g.id FROM game_record g JOIN game_analysis a ON a.gameId = g.id '
    'WHERE g.userId = ? AND g.finishedAt >= ? AND g.finishedAt < ?',
    [userId, start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
  ))
    row['id']! as String,
];

/// The progress of a comparison: games done out of the total; null when none runs.
typedef MaiaProgress = ({int done, int total});

final maiaComparisonProvider = NotifierProvider<MaiaComparison, MaiaProgress?>(
  MaiaComparison.new,
  name: 'MaiaComparisonProvider',
);

/// Compares the user's analysed games of a month with players at their rating, one game at a time,
/// keeping each game's result so that it's never compared again.
class MaiaComparison() extends Notifier<MaiaProgress?> {
  bool _stop = false;

  @override
  MaiaProgress? build() => null;

  void stop() => _stop = true;

  /// Compares the month's analysed games not compared yet. Throws when Maia can't run.
  Future<void> compareMonth(DateTime start, DateTime end) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null || state != null) return;
    final userId = authUser.user.id.value;
    _stop = false;
    final db = await ref.read(knightlyDatabaseProvider.future);
    // Games compared before the ladder was kept are compared again.
    final done = {
      for (final row in await db.query(
        'maia_game',
        columns: ['gameId'],
        where: 'userId = ? AND version >= ?',
        whereArgs: [userId, _kComparisonVersion],
      ))
        row['gameId']! as String,
    };
    final ids = (await _analysedGameIds(db, userId, start, end)).where((id) => !done.contains(id));
    final todo = ids.toList();
    if (todo.isEmpty) return;
    // Kept alive (and the model in memory) for the whole comparison.
    final keep = ref.listen(maiaPredictorProvider, (_, _) {});
    final predictor = ref.read(maiaPredictorProvider);
    state = (done: 0, total: todo.length);
    try {
      for (final chunk in todo.slices(50)) {
        final games = await ref
            .read(lichessClientProvider)
            .postReadNdJsonList(
              Uri(path: '/api/games/export/_ids', queryParameters: {'moves': 'true'}),
              headers: {'Accept': 'application/x-ndjson'},
              body: chunk.join(','),
              mapper: (json) => maiaGameFromJson(json, userId),
            );
        for (final game in games) {
          if (_stop) return;
          if (game != null) {
            final saved = await loadLocalAnalysis(db, GameId(game.id));
            if (saved != null) {
              final moves = await compareGame(game, saved.evals, predictor);
              await _save(db, userId, game.id, moves);
            }
          }
          state = (done: (state?.done ?? 0) + 1, total: todo.length);
        }
        // Games lichess didn't send (deleted): not asked again.
        for (final id in chunk.where((id) => !games.any((g) => g?.id == id))) {
          await _save(db, userId, id, const []);
        }
      }
    } catch (e, st) {
      _logger.warning('Could not compare with Maia', e, st);
      rethrow;
    } finally {
      keep.close();
      state = null;
    }
  }

  Future<void> _save(Database db, String userId, String gameId, List<MaiaMove> moves) =>
      db.transaction((txn) async {
        for (final move in moves) {
          await txn.insert('maia_move', {
            'gameId': move.gameId,
            'userId': userId,
            'ply': move.ply,
            'found': move.found ? 1 : 0,
            'expected': move.expected,
            'rating': move.rating,
            'san': move.san,
            'opponent': move.opponent,
            'playedAt': move.playedAt.millisecondsSinceEpoch,
            'ladder': move.ladder != null ? jsonEncode(move.ladder!.toList()) : null,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await txn.insert('maia_game', {
          'gameId': gameId,
          'userId': userId,
          'comparedAt': DateTime.now().millisecondsSinceEpoch,
          'version': _kComparisonVersion,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
}

/// The headline of the comparison: "You found the best move 12 points more often than players rated
/// about 1510 do in the same positions, up from 5 in October."
String maiaHeadline(MaiaMonth month, {MaiaMonth? previous, String? previousName}) {
  final edge = month.edge;
  final players = 'players rated about ${month.rating} do in the same positions';
  final main = edge > 0
      ? 'You found the best move $edge points more often than $players'
      : edge < 0
      ? 'You found the best move ${-edge} points less often than $players'
      : 'You found the best move as often as $players';
  if (previous == null || !previous.enough || previousName == null) return '$main.';
  final trend = previous.edge < edge
      ? 'up'
      : previous.edge > edge
      ? 'down'
      : 'the same as';
  return '$main, $trend from ${previous.edge} in $previousName.';
}

/// "1620", "below 800", "2400 or more".
String moveLevelLabel(({int rating, bool below, bool above}) level) => level.below
    ? 'below ${level.rating}'
    : level.above
    ? '${level.rating} or more'
    : '${level.rating}';

/// The sentence under the move level: "In your positions, you found the best move as often as a
/// player rated about 1620 would, up from 1550 in October."
String moveLevelSentence(
  ({int rating, bool below, bool above}) level, {
  ({int rating, bool below, bool above})? previous,
  String? previousName,
}) {
  final main = level.below
      ? 'In your positions, you found the best move less often than players rated '
            '${level.rating} would'
      : level.above
      ? 'In your positions, you found the best move as often as players rated ${level.rating} '
            'or more would'
      : 'In your positions, you found the best move as often as a player rated about '
            '${level.rating} would';
  if (previous == null || previousName == null) return '$main.';
  final trend = previous.rating < level.rating
      ? 'up'
      : previous.rating > level.rating
      ? 'down'
      : 'the same as';
  return '$main, $trend from ${moveLevelLabel(previous)} in $previousName.';
}
