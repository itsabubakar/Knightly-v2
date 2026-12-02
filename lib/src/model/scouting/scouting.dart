import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/game/game_status.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/model/settings/preferences_storage.dart';

/// Scouting a player: a report on their recent public games and a game plan drawn from it, to
/// prepare a game against them. Rules only (no AI): each point of the plan shows its numbers.
///
/// Never while the user has a game on against them: looking an opponent up during a game is
/// outside help (see the scout controller).

/// The time controls a scout can read.
enum ScoutSpeed(final String label, final IList<Speed> speeds) {
  all('All', IListConst([.ultraBullet, .bullet, .blitz, .rapid, .classical, .correspondence])),
  blitz('Blitz', IListConst([.blitz])),
  rapid('Rapid', IListConst([.rapid])),
  classical('Classical', IListConst([.classical])),
}

/// How many of their most recent games a scout reads.
const kScoutGamesChoices = [50, 100, 200, 500];

/// How many of their games without lichess analysis the phone may analyse.
const kScoutPhoneGamesChoices = [10, 20, 50];

/// The choices of the scout setup, remembered for the next scout.
@immutable
class const ScoutSettings({
  final int games = 100,
  final ScoutSpeed speed = .all,

  /// Whether the phone analyses the games lichess hasn't, for the accuracy.
  final bool phoneAnalysis = true,

  /// How many of them, at most.
  final int phoneGames = 20,
}) implements Serializable {
  factory fromJson(Map<String, dynamic> json) {
    int choice(Object? value, List<int> choices, int fallback) =>
        choices.contains(value) ? value! as int : fallback;
    return ScoutSettings(
      games: choice(json['games'], kScoutGamesChoices, 100),
      speed: ScoutSpeed.values.asNameMap()[json['speed']] ?? .all,
      phoneAnalysis: json['phoneAnalysis'] as bool? ?? true,
      phoneGames: choice(json['phoneGames'], kScoutPhoneGamesChoices, 20),
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'games': games,
    'speed': speed.name,
    'phoneAnalysis': phoneAnalysis,
    'phoneGames': phoneGames,
  };

  ScoutSettings copyWith({int? games, ScoutSpeed? speed, bool? phoneAnalysis, int? phoneGames}) =>
      ScoutSettings(
        games: games ?? this.games,
        speed: speed ?? this.speed,
        phoneAnalysis: phoneAnalysis ?? this.phoneAnalysis,
        phoneGames: phoneGames ?? this.phoneGames,
      );

  @override
  bool operator ==(Object other) =>
      other is ScoutSettings &&
      other.games == games &&
      other.speed == speed &&
      other.phoneAnalysis == phoneAnalysis &&
      other.phoneGames == phoneGames;

  @override
  int get hashCode => Object.hash(games, speed, phoneAnalysis, phoneGames);
}

final scoutSettingsProvider = NotifierProvider<ScoutSettingsPreferences, ScoutSettings>(
  ScoutSettingsPreferences.new,
  name: 'ScoutSettingsProvider',
);

class ScoutSettingsPreferences()
    extends Notifier<ScoutSettings>
    with PreferencesStorage<ScoutSettings> {
  @override
  @protected
  PrefCategory get prefCategory => PrefCategory.scout;

  @override
  @protected
  ScoutSettings get defaults => const ScoutSettings();

  @override
  ScoutSettings fromJson(Map<String, dynamic> json) => ScoutSettings.fromJson(json);

  @override
  ScoutSettings build() => fetch();

  Future<void> set(ScoutSettings settings) => save(settings);
}

/// The phases of a game, as lichess divides it.
enum GamePhase(final String label) {
  opening('Opening'),
  middlegame('Middlegame'),
  endgame('Endgame'),
}

/// How the scouted player played in an analysed game.
typedef ScoutAnalysis = ({
  int accuracy,
  int blunders,

  /// The accuracy in each phase the player reached (and moved in).
  IMap<GamePhase, int> phases,

  /// Whether the phone made the analysis (lichess's otherwise).
  bool phone,
});

/// One of the scouted player's games, as the scout reads it.
@immutable
class const ScoutGame({
  required final GameId id,
  required final DateTime playedAt,
  required final Speed speed,

  /// The scouted player's side.
  required final Side side,

  /// Their result: 1 a win, 0.5 a draw, 0 a loss.
  required final double result,
  required final GameStatus status,

  /// The opening's family ("Sicilian Defense"), if lichess named it.
  required final String? opening,
  required final int? rating,
  required final int? opponentRating,

  /// The moves, in SAN.
  required final IList<String> moves,

  /// The evaluation of each position by lichess's analysis (the starting one first), when the game
  /// was analysed there.
  required final IList<PositionEval>? evals,
  required final Division? division,

  /// The analysis of the game for the scouted player: lichess's, or the phone's once made.
  required final ScoutAnalysis? analysis,

  /// The ply after which neither side had a queen left, if that happened.
  final int? queensOffAt,

  /// The share of their time they had used after their 15th move (0 to 1), from the clocks lichess
  /// keeps; null without a clock or before move 15.
  final double? clockUsedByMove15,
}) {
  ScoutGame withAnalysis(ScoutAnalysis analysis) => ScoutGame(
    id: id,
    playedAt: playedAt,
    speed: speed,
    side: side,
    result: result,
    status: status,
    opening: opening,
    rating: rating,
    opponentRating: opponentRating,
    moves: moves,
    evals: evals,
    division: division,
    analysis: analysis,
    queensOffAt: queensOffAt,
    clockUsedByMove15: clockUsedByMove15,
  );

  /// The game of [player] in the json of the games export (`/api/games/user/{name}`, with moves,
  /// evals, accuracy, division and opening), or null when the scout leaves it out: a variant, a
  /// game against the computer, or one that didn't really happen (aborted, not started).
  static ScoutGame? fromServerJson(Map<String, dynamic> json, UserId player) {
    if (json['variant'] != 'standard') return null;
    final status = GameStatus.nameMap[json['status'] as String? ?? ''];
    if (status == null ||
        status.value < GameStatus.mate.value ||
        status == GameStatus.noStart ||
        status == GameStatus.unknownFinish) {
      return null;
    }
    final players = json['players'] as Map<String, dynamic>;
    final white = players['white'] as Map<String, dynamic>;
    final black = players['black'] as Map<String, dynamic>;
    String? idOf(Map<String, dynamic> p) => (p['user'] as Map<String, dynamic>?)?['id'] as String?;
    final Side side;
    if (idOf(white) == player.value) {
      side = Side.white;
    } else if (idOf(black) == player.value) {
      side = Side.black;
    } else {
      return null;
    }
    final me = side == Side.white ? white : black;
    final them = side == Side.white ? black : white;
    if (them['aiLevel'] != null) return null;
    final speed = Speed.nameMap[json['speed'] as String? ?? ''];
    if (speed == null) return null;
    final winner = json['winner'] as String?;
    final moves = (json['moves'] as String? ?? '').split(' ').where((m) => m.isNotEmpty).toIList();

    final analysisJson = json['analysis'] as List<dynamic>?;
    final evals = analysisJson != null && analysisJson.length >= moves.length
        ? IList<PositionEval>([
            // lichess's analysis starts after the first move; the starting position is +0.15.
            (cp: 15, mate: null, pv: const <String>[]),
            for (final item in analysisJson.take(moves.length))
              (
                cp: (item as Map<String, dynamic>)['eval'] as int?,
                mate: item['mate'] as int?,
                pv: const <String>[],
              ),
          ])
        : null;
    final divisionJson = json['division'] as Map<String, dynamic>?;
    final division = divisionJson != null
        ? Division(middlegame: divisionJson['middle'] as int?, endgame: divisionJson['end'] as int?)
        : null;
    final playerAnalysis = me['analysis'] as Map<String, dynamic>?;
    final accuracy = playerAnalysis?['accuracy'] as int?;
    final openingName = (json['opening'] as Map<String, dynamic>?)?['name'] as String?;
    final positions = positionsOf(moves);
    // The clock after each move (centiseconds), and the time control (seconds).
    final clocks = (json['clocks'] as List<dynamic>?)?.cast<int>();
    final clock = json['clock'] as Map<String, dynamic>?;
    double? clockUsed;
    if (clocks != null && clock != null) {
      // Their 15th move: ply 29 as White, 30 as Black (clocks[0] is after the first move).
      final index = side == Side.white ? 28 : 29;
      final available = ((clock['initial'] as int) + 15 * (clock['increment'] as int)) * 100;
      if (clocks.length > index && available > 0) {
        clockUsed = ((available - clocks[index]) / available).clamp(0.0, 1.0);
      }
    }

    return ScoutGame(
      id: GameId(json['id'] as String),
      playedAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
      speed: speed,
      side: side,
      result: winner == null ? 0.5 : (winner == side.name ? 1 : 0),
      status: status,
      opening: openingName != null ? openingFamily(openingName) : null,
      rating: me['rating'] as int?,
      opponentRating: them['rating'] as int?,
      moves: moves,
      evals: evals,
      division: division,
      analysis: evals != null && accuracy != null
          ? (
              accuracy: accuracy,
              blunders: playerAnalysis?['blunder'] as int? ?? 0,
              // Without lichess's division, the phases are worked out from the moves.
              phases: phaseAccuracies(
                evals,
                side: side,
                division: division ?? divideGame(positions),
              ),
              phone: false,
            )
          : null,
      queensOffAt: queensOffPly(positions),
      clockUsedByMove15: clockUsed,
    );
  }
}

/// The family of an opening: its name before the variation ("Sicilian Defense: Najdorf Variation"
/// is a "Sicilian Defense").
String openingFamily(String name) => name.split(':').first.trim();

/// The accuracy of [side] in each phase of a game, from the evaluation of each position (the
/// starting one first) and where the middlegame and the endgame start (plies).
IMap<GamePhase, int> phaseAccuracies(
  IList<PositionEval> evals, {
  required Side side,
  required Division? division,
}) {
  final middle = division?.middlegame;
  final end = division?.endgame;
  final byPhase = <GamePhase, List<double>>{};
  for (var i = 0; i + 1 < evals.length; i++) {
    final mover = i.isEven ? Side.white : Side.black;
    if (mover != side) continue;
    // The phase of the move, by the ply it leads to (as the analysis summary counts it).
    final ply = i + 1;
    final phase = middle == null || ply < middle
        ? GamePhase.opening
        : (end == null || ply < end ? GamePhase.middlegame : GamePhase.endgame);
    final before = winPercent(cappedCp(evals[i]));
    final after = winPercent(cappedCp(evals[i + 1]));
    final accuracy = side == Side.white
        ? moveAccuracy(before, after)
        : moveAccuracy(100 - before, 100 - after);
    byPhase.putIfAbsent(phase, () => []).add(accuracy);
  }
  return {
    for (final MapEntry(key: phase, value: list) in byPhase.entries) phase: list.average.round(),
  }.lock;
}

/// Where the middlegame and the endgame of a game start (plies), as lichess's divider puts them,
/// for a game the phone analysed: the middlegame once 10 or fewer pieces (not pawns or kings) are
/// left or a back rank is thinned out, the endgame once 6 or fewer are left.
///
/// lichess also starts the middlegame when the pawns and pieces mix in the centre; that rule is
/// left out, so the middlegame may start a few moves later than on lichess.
Division divideGame(List<Position> positions) {
  int? middle;
  int? end;
  for (final (ply, position) in positions.indexed) {
    final board = position.board;
    final pieces = board.occupied.diff(board.pawns).diff(board.kings).size;
    final whiteBack = (board.white & SquareSet.firstRank).size;
    final blackBack = (board.black & SquareSet.eighthRank).size;
    if (middle == null && (pieces <= 10 || whiteBack < 4 || blackBack < 4)) middle = ply;
    if (middle != null && end == null && pieces <= 6) end = ply;
  }
  return Division(middlegame: middle, endgame: end);
}

/// The scouted player's analysis of a game the phone analysed, from the evaluation of each of its
/// [positions] (the starting one first).
ScoutAnalysis phoneAnalysisOf(
  List<Position> positions,
  List<PositionEval> evals, {
  required Side side,
}) {
  final advice = [
    for (var i = 0; i + 1 < evals.length; i++)
      if (positions[i + 1].isCheckmate)
        null
      else
        adviseMove(mover: positions[i].turn, before: evals[i], after: evals[i + 1], bestSan: null),
  ];
  final summary = summarise(firstMover: Side.white, evals: evals, advice: advice);
  final mine = side == Side.white ? summary.white : summary.black;
  return (
    accuracy: mine.accuracy,
    blunders: mine.blunders,
    phases: phaseAccuracies(evals.lock, side: side, division: divideGame(positions)),
    phone: true,
  );
}

/// The positions of a game from the start, after each of [moves] (SAN); it stops at a move that
/// can't be played.
List<Position> positionsOf(Iterable<String> moves) {
  Position position = Chess.initial;
  final positions = [position];
  for (final san in moves) {
    final move = position.parseSan(san);
    if (move == null) break;
    position = position.playUnchecked(move);
    positions.add(position);
  }
  return positions;
}

/// The ply after which neither side had a queen left in [positions] (the starting one first), if
/// that happened.
int? queensOffPly(List<Position> positions) {
  for (final (ply, position) in positions.indexed) {
    if (position.board.queens.isEmpty) return ply;
  }
  return null;
}

/// A player's results in a group of games.
@immutable
class const ScoutScore({final int wins = 0, final int draws = 0, final int losses = 0}) {
  int get games => wins + draws + losses;

  /// Points per game, from 0 to 1.
  double get score => games == 0 ? 0 : (wins + draws / 2) / games;

  /// The score in percent, rounded.
  int get percent => (score * 100).round();

  ScoutScore add(double result) => ScoutScore(
    wins: wins + (result == 1 ? 1 : 0),
    draws: draws + (result == 0.5 ? 1 : 0),
    losses: losses + (result == 0 ? 1 : 0),
  );

  @override
  bool operator ==(Object other) =>
      other is ScoutScore && other.wins == wins && other.draws == draws && other.losses == losses;

  @override
  int get hashCode => Object.hash(wins, draws, losses);

  @override
  String toString() => 'ScoutScore($wins/$draws/$losses)';
}

/// An opening family a player played with one colour, and their results in it.
typedef ScoutOpening = ({String name, Side side, ScoutScore score});

/// How a player's losses ended.
typedef ScoutLosses = ({int resigned, int checkmated, int onTime, int other});

/// The accuracy of the analysed games.
typedef ScoutAccuracy = ({
  int games,
  int fromLichess,
  int fromPhone,
  int accuracy,
  double blundersPerGame,
  IMap<GamePhase, int> phases,
});

/// A point of the game plan: what to do, and the numbers behind it.
typedef ScoutPoint = ({String title, String detail});

/// The games a report needs for a game plan.
const kScoutPlanMinGames = 10;

/// The analysed games the accuracy needs.
const kScoutAccuracyMinGames = 3;

/// The rating gap that makes an opponent stronger or weaker.
const kScoutRatingGap = 50;

/// The report on a player's games.
@immutable
class const ScoutReport({
  required final int games,
  required final ScoutScore overall,
  required final ScoutScore asWhite,
  required final ScoutScore asBlack,

  /// Every opening family they played, most played first.
  required final IList<ScoutOpening> openings,
  required final ScoutLosses losses,

  /// Null with fewer than [kScoutAccuracyMinGames] analysed games.
  required final ScoutAccuracy? accuracy,

  /// Against opponents rated [kScoutRatingGap] or more above them, and below them.
  required final ScoutScore vsStronger,
  required final ScoutScore vsWeaker,

  /// Up to 5 points, the strongest first; empty under [kScoutPlanMinGames] games.
  required final IList<ScoutPoint> plan,
}) {
  /// The most played openings with [side], at most [count].
  IList<ScoutOpening> openingsWith(Side side, {int count = 3}) =>
      openings.where((o) => o.side == side).take(count).toIList();

  bool get enoughForPlan => games >= kScoutPlanMinGames;
}

/// The report on [games] (the scouted player's).
ScoutReport scoutReport(Iterable<ScoutGame> games) {
  var overall = const ScoutScore();
  var asWhite = const ScoutScore();
  var asBlack = const ScoutScore();
  var vsStronger = const ScoutScore();
  var vsWeaker = const ScoutScore();
  final openings = <(String, Side), ScoutScore>{};
  var resigned = 0;
  var checkmated = 0;
  var onTime = 0;
  var other = 0;
  final analysed = <ScoutAnalysis>[];

  for (final game in games) {
    overall = overall.add(game.result);
    if (game.side == Side.white) {
      asWhite = asWhite.add(game.result);
    } else {
      asBlack = asBlack.add(game.result);
    }
    if (game.opening case final name?) {
      final key = (name, game.side);
      openings[key] = (openings[key] ?? const ScoutScore()).add(game.result);
    }
    if (game.rating case final rating? when game.opponentRating != null) {
      final gap = game.opponentRating! - rating;
      if (gap >= kScoutRatingGap) vsStronger = vsStronger.add(game.result);
      if (gap <= -kScoutRatingGap) vsWeaker = vsWeaker.add(game.result);
    }
    if (game.result == 0) {
      switch (game.status) {
        case GameStatus.resign:
          resigned++;
        case GameStatus.mate:
          checkmated++;
        case GameStatus.outoftime:
          onTime++;
        case _:
          other++;
      }
    }
    if (game.analysis case final analysis?) analysed.add(analysis);
  }

  final ScoutAccuracy? accuracy;
  if (analysed.length >= kScoutAccuracyMinGames) {
    accuracy = (
      games: analysed.length,
      fromLichess: analysed.where((a) => !a.phone).length,
      fromPhone: analysed.where((a) => a.phone).length,
      accuracy: analysed.map((a) => a.accuracy).average.round(),
      blundersPerGame: analysed.map((a) => a.blunders).average,
      phases: {
        for (final phase in GamePhase.values)
          if (analysed.map((a) => a.phases[phase]).nonNulls.toList() case final values
              when values.length >= kScoutAccuracyMinGames)
            phase: values.average.round(),
      }.lock,
    );
  } else {
    accuracy = null;
  }

  final sortedOpenings = [
    for (final MapEntry(key: (name, side), value: score) in openings.entries)
      (name: name, side: side, score: score),
  ].sortedByCompare<int>((o) => o.score.games, (a, b) => b.compareTo(a)).toIList();
  final losses = (resigned: resigned, checkmated: checkmated, onTime: onTime, other: other);

  return ScoutReport(
    games: overall.games,
    overall: overall,
    asWhite: asWhite,
    asBlack: asBlack,
    openings: sortedOpenings,
    losses: losses,
    accuracy: accuracy,
    vsStronger: vsStronger,
    vsWeaker: vsWeaker,
    plan: overall.games < kScoutPlanMinGames
        ? const IListConst([])
        : _plan(openings: sortedOpenings, losses: losses, games: games.toList()),
  );
}

/// The openings with fewer games say nothing.
const _kOpeningMinGames = 3;

/// The groups of games compared (queens off and on, short and long games) need as many each.
const _kGroupMinGames = 5;

/// A gap in score between two groups of games that says something: 15 points.
const _kScoreGap = 0.15;

/// The queens off before move 25: by ply 50.
const _kQueensOffPly = 50;

/// A game over by move 30, and one past move 50.
const _kShortGamePlies = 60;
const _kLongGamePlies = 100;

/// The game plan: up to 5 points, each a decision for the game (what to play, what kind of game
/// to aim for, how to use the clock), the biggest difference first. Accuracy isn't in it: it
/// describes, it doesn't decide.
IList<ScoutPoint> _plan({
  required IList<ScoutOpening> openings,
  required ScoutLosses losses,
  required List<ScoutGame> games,
}) {
  // Each point with how strongly the numbers say it, to keep the strongest.
  final points = <(double, ScoutPoint)>[];
  String side(Side s) => s == Side.white ? 'White' : 'Black';
  String gamesText(int n) => n == 1 ? '1 game' : '$n games';
  ScoutScore scoreOf(Iterable<ScoutGame> list) =>
      list.fold(const ScoutScore(), (score, game) => score.add(game.result));
  double strength(double gap, int n) => gap.abs() * math.sqrt(n);

  // What to play: the openings they score badly in, and those they score well in.
  for (final opening in openings) {
    final ScoutOpening(:name, side: theirs, :score) = opening;
    if (score.games < _kOpeningMinGames) continue;
    final yours = side(theirs.opposite);
    final as = 'As ${side(theirs)} they score ${score.percent}% in it (${gamesText(score.games)}).';
    if (score.score <= 0.4) {
      points.add((
        strength(score.score - 0.5, score.games),
        (title: 'With $yours, play the $name', detail: as),
      ));
    } else if (score.score >= 0.65) {
      points.add((
        strength(score.score - 0.5, score.games),
        (title: 'With $yours, keep away from the $name', detail: as),
      ));
    }
  }

  // Trade queens, or keep them on: their score when the queens come off before move 25, against
  // the games as long where they stay on.
  final off = games.where((g) => g.queensOffAt != null && g.queensOffAt! <= _kQueensOffPly);
  final on = games.where(
    (g) =>
        g.moves.length > _kQueensOffPly &&
        (g.queensOffAt == null || g.queensOffAt! > _kQueensOffPly),
  );
  final offScore = scoreOf(off);
  final onScore = scoreOf(on);
  if (offScore.games >= _kGroupMinGames && onScore.games >= _kGroupMinGames) {
    final gap = onScore.score - offScore.score;
    if (gap >= _kScoreGap) {
      points.add((
        strength(gap, offScore.games + onScore.games),
        (
          title: 'Trade queens',
          detail:
              'They score ${offScore.percent}% when the queens come off before move 25 '
              '(${gamesText(offScore.games)}), ${onScore.percent}% when they stay on.',
        ),
      ));
    } else if (-gap >= _kScoreGap) {
      points.add((
        strength(gap, offScore.games + onScore.games),
        (
          title: 'Keep the queens on',
          detail:
              'They score ${onScore.percent}% when the queens stay on, ${offScore.percent}% when '
              'they come off before move 25 (${gamesText(offScore.games)}).',
        ),
      ));
    }
  }

  // A short game or a long one.
  final short = scoreOf(games.where((g) => g.moves.length <= _kShortGamePlies));
  final long = scoreOf(games.where((g) => g.moves.length > _kLongGamePlies));
  if (short.games >= _kGroupMinGames && long.games >= _kGroupMinGames) {
    final gap = short.score - long.score;
    if (gap >= _kScoreGap) {
      points.add((
        strength(gap, short.games + long.games),
        (
          title: 'Keep the game long',
          detail:
              'They score ${short.percent}% in games over by move 30, ${long.percent}% in games '
              'that pass move 50 (${gamesText(long.games)}).',
        ),
      ));
    } else if (-gap >= _kScoreGap) {
      points.add((
        strength(gap, short.games + long.games),
        (
          title: 'Go for a sharp, short game',
          detail:
              'They score ${long.percent}% in games that pass move 50, ${short.percent}% in games '
              'over by move 30 (${gamesText(short.games)}).',
        ),
      ));
    }
  }

  // The clock: losses on time, and how much of it they use early.
  final allLosses = losses.resigned + losses.checkmated + losses.onTime + losses.other;
  final timed = games.map((g) => g.clockUsedByMove15).nonNulls.toList();
  final usedEarly = timed.length >= _kGroupMinGames * 2 ? timed.average : null;
  final onTimeShare = allLosses >= 4 ? losses.onTime / allLosses : 0.0;
  final clockFacts = [
    if (losses.onTime > 0) '${losses.onTime} of their $allLosses losses were on time',
    if (usedEarly != null)
      '${losses.onTime > 0 ? 'by' : 'By'} move 15 they have used ${(usedEarly * 100).round()}% of it',
  ];
  if (onTimeShare > 0.25 || (usedEarly != null && usedEarly > 1 / 3)) {
    points.add((
      math.max(onTimeShare, usedEarly ?? 0) * 2,
      (title: 'Make them use their clock', detail: '${clockFacts.join('; ')}.'),
    ));
  }

  // Play on, or expect them to: how their losses end.
  if (allLosses >= 10) {
    final toTheEnd = losses.checkmated + losses.onTime;
    if (toTheEnd / allLosses >= 0.4) {
      points.add((
        toTheEnd / allLosses,
        (
          title: "Don't expect a resignation",
          detail:
              '$toTheEnd of their $allLosses losses went to checkmate or the clock: they play on '
              'in lost positions.',
        ),
      ));
    } else if (losses.resigned / allLosses >= 0.85) {
      points.add((
        losses.resigned / allLosses * 0.8,
        (
          title: 'Get an edge, and they give up',
          detail: '${losses.resigned} of their $allLosses losses were resignations.',
        ),
      ));
    }
  }

  return points
      .sortedByCompare<double>((p) => p.$1, (a, b) => b.compareTo(a))
      .take(5)
      .map((p) => p.$2)
      .toIList();
}
