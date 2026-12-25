import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/game/game_filter.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/game/game_status.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/auto_tagger.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:logging/logging.dart';

final _logger = Logger('AutoTagRun');

/// About how long a game takes to tag: analysed on the phone first, or already analysed.
const kAutoTagAnalyseTime = Duration(seconds: 25);
const kAutoTagQuickTime = Duration(seconds: 3);

/// A game of the user's that an Auto-tag games run can tag.
typedef AutoTagCandidate = ({
  GameId id,
  String opponent,
  Perf perf,
  GameResult? result,
  DateTime playedAt,

  /// The user's side.
  Side side,

  /// Whether the game is analysed on the phone already: tagging it is quick.
  bool analysed,

  /// Whether the game has tags already (Knightly's or the user's).
  bool tagged,

  /// The game's last position, for its little board.
  String? lastFen,
});

/// About how long tagging [games] takes.
Duration autoTagTime(Iterable<AutoTagCandidate> games) => games.fold(
  Duration.zero,
  (sum, game) => sum + (game.analysed ? kAutoTagQuickTime : kAutoTagAnalyseTime),
);

/// The user's standard games played from [since] (to [until]) in [perfs], the latest first: those
/// not tagged yet only, unless [all].
Future<IList<AutoTagCandidate>> autoTagCandidates(
  Ref ref, {
  required DateTime since,
  DateTime? until,
  ISet<Perf> perfs = kAutoTagPerfs,
  bool all = false,
  int max = 300,
}) async {
  final authUser = ref.read(authControllerProvider);
  if (authUser == null || perfs.isEmpty) return const IListConst([]);
  final userId = authUser.user.id;
  final db = await ref.read(knightlyDatabaseProvider.future);
  final games = await ref
      .read(gameRepositoryProvider)
      .getUserGames(
        userId,
        max: max,
        since: since,
        until: until,
        filter: GameFilterState(perfs: perfs),
      );
  final scanned = {
    for (final row in await db.query(
      'auto_tag_scan',
      columns: ['gameId'],
      where: 'userId = ?',
      whereArgs: [userId.value],
    ))
      row['gameId']! as String,
  };
  final userTagged = {
    for (final row in await db.query(
      'move_tag',
      columns: ['gameId'],
      distinct: true,
      where: 'userId = ?',
      whereArgs: [userId.value],
    ))
      row['gameId']! as String,
  };
  final ids = [for (final (:game, pov: _) in games) game.id.value];
  final analysed = ids.isEmpty
      ? const <String>{}
      : {
          for (final row in await db.query(
            'game_analysis',
            columns: ['gameId'],
            where: 'gameId IN (${List.filled(ids.length, '?').join(', ')})',
            whereArgs: ids,
          ))
            row['gameId']! as String,
        };
  return [
    for (final (:game, :pov) in games)
      if (game.variant == Variant.standard &&
          game.status.value >= GameStatus.mate.value &&
          game.status != GameStatus.noStart)
        if (all || !(scanned.contains(game.id.value) || userTagged.contains(game.id.value)))
          (
            id: game.id,
            opponent: switch (pov == Side.white ? game.black : game.white) {
              final player => player.user?.name ?? player.name ?? 'Anonymous',
            },
            perf: game.perf,
            result: switch (game.winner) {
              null => GameResult.draw,
              final side when side == pov => GameResult.win,
              _ => GameResult.loss,
            },
            playedAt: game.lastMoveAt,
            side: pov,
            analysed: analysed.contains(game.id.value),
            tagged: scanned.contains(game.id.value) || userTagged.contains(game.id.value),
            lastFen: game.lastFen,
          ),
  ].toIList();
}

/// Which games an Auto-tag games run tags: played from [since] (to [until]) in [perfs], all of
/// them or those not tagged yet only.
typedef AutoTagRange = ({DateTime since, DateTime? until, ISet<Perf> perfs, bool all});

/// The games of [AutoTagRange] (see [autoTagCandidates]). Empty when they can't be listed
/// (offline).
final autoTagCandidatesProvider = FutureProvider.autoDispose
    .family<IList<AutoTagCandidate>, AutoTagRange>((Ref ref, AutoTagRange range) async {
      try {
        return await autoTagCandidates(
          ref,
          since: range.since,
          until: range.until,
          perfs: range.perfs,
          all: range.all,
        );
      } catch (e) {
        return const IListConst([]);
      }
    }, name: 'AutoTagCandidatesProvider');

/// The last [days] days, from the start of a day: the same range all day long.
AutoTagRange lastDaysRange(int days, {DateTime? now}) {
  final today = now ?? DateTime.now();
  return (
    since: DateTime(today.year, today.month, today.day).subtract(Duration(days: days)),
    until: null,
    perfs: kAutoTagPerfs,
    all: false,
  );
}

/// The user's games of the last 30 days not tagged yet, for the Insights card.
final untaggedGamesProvider = FutureProvider.autoDispose<IList<AutoTagCandidate>>((Ref ref) {
  return ref.watch(autoTagCandidatesProvider(lastDaysRange(kAutoTagPeriod.inDays)).future);
}, name: 'UntaggedGamesProvider');

/// A game of an Auto-tag games run.
@immutable
class const AutoTagRunGame({
  required final AutoTagCandidate game,
  final bool done = false,

  /// The tags Knightly put.
  final IList<String> added = const IListConst([]),

  /// The tactic named in each of [added], in the same order: a [TacticTheme]'s name, or null.
  final IList<String?> themes = const IListConst([]),

  /// The user's own tags in the game, kept.
  final IList<String> yours = const IListConst([]),

  /// The first tagged move (the number of moves up to and including it), if any.
  final int? firstPly,
}) {
  /// The tactic named in [added]'s tag at [index], if any.
  String? themeAt(int index) => themes.elementAtOrNull(index);

  AutoTagRunGame finished({
    required IList<String> added,
    required IList<String?> themes,
    required IList<String> yours,
    required int? firstPly,
  }) => AutoTagRunGame(
    game: game,
    done: true,
    added: added,
    themes: themes,
    yours: yours,
    firstPly: firstPly,
  );
}

enum AutoTagRunStatus() {
  running,
  done,
  stopped,
}

/// An Auto-tag games run: the games, one at a time.
@immutable
class const AutoTagRunState({
  required final IList<AutoTagRunGame> games,
  required final AutoTagRunStatus status,

  /// The game being tagged.
  final int current = 0,

  /// How far the analysis of the current game has got, when it's analysed first.
  final ({int evaluated, int moves})? analysing,
}) {
  int get done => games.where((game) => game.done).length;
  int get total => games.length;
  bool get isRunning => status == AutoTagRunStatus.running;
  AutoTagRunGame? get now => isRunning && current < games.length ? games[current] : null;
  int get tagsAdded => games.fold(0, (sum, game) => sum + game.added.length);
  int get yoursKept => games.fold(0, (sum, game) => sum + game.yours.length);

  /// The games with nothing flagged.
  int get nothingFound => games.where((game) => game.done && game.added.isEmpty).length;

  /// The tags put, by tag id, the most first.
  IList<MapEntry<String, int>> get found {
    final counts = <String, int>{};
    for (final game in games) {
      for (final id in game.added) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).toIList();
  }

  /// The tactics named in the tags [tagId] put, by [TacticTheme] name, the most first.
  IList<MapEntry<String, int>> tacticsOf(String tagId) {
    final counts = <String, int>{};
    for (final game in games) {
      for (final (i, id) in game.added.indexed) {
        if (id != tagId) continue;
        if (game.themeAt(i) case final theme?) counts[theme] = (counts[theme] ?? 0) + 1;
      }
    }
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).toIList();
  }

  /// About how long the games left take.
  Duration get timeLeft => autoTagTime([
    for (final game in games)
      if (!game.done) game.game,
  ]);

  AutoTagRunState copyWith({
    IList<AutoTagRunGame>? games,
    AutoTagRunStatus? status,
    int? current,
    ({int evaluated, int moves})? analysing,
  }) => AutoTagRunState(
    games: games ?? this.games,
    status: status ?? this.status,
    current: current ?? this.current,
    analysing: analysing,
  );
}

/// The Auto-tag games run: it belongs to the app, not to a screen, so leaving the screen lets it
/// carry on, and coming back finds it where it is. Null when there's none.
final autoTagRunProvider = NotifierProvider<AutoTagRunNotifier, AutoTagRunState?>(
  AutoTagRunNotifier.new,
  name: 'AutoTagRunProvider',
);

class AutoTagRunNotifier() extends Notifier<AutoTagRunState?> {
  @override
  AutoTagRunState? build() => null;

  /// Tags [games], one after the other. Nothing if a run is going on.
  void start(Iterable<AutoTagCandidate> games) {
    if (state?.isRunning ?? false) return;
    state = AutoTagRunState(
      games: [for (final game in games) AutoTagRunGame(game: game)].toIList(),
      status: AutoTagRunStatus.running,
    );
    unawaited(_run());
  }

  /// Stops after the game being tagged: the games done stay done.
  void stop() {
    if (state case final run? when run.isRunning) {
      state = run.copyWith(status: AutoTagRunStatus.stopped);
    }
  }

  /// Goes on with the games left of a stopped run.
  void resume() {
    if (state case final run? when run.status == AutoTagRunStatus.stopped) {
      state = run.copyWith(status: AutoTagRunStatus.running);
      unawaited(_run());
    }
  }

  /// Forgets a finished or stopped run.
  void dismiss() {
    if (!(state?.isRunning ?? true)) state = null;
  }

  Future<void> _run() async {
    final tagging = ref.read(autoTaggingProvider);
    while (true) {
      final run = state;
      if (run == null || !run.isRunning) return;
      final index = run.games.indexWhere((game) => !game.done);
      if (index < 0) {
        state = run.copyWith(status: AutoTagRunStatus.done);
        return;
      }
      state = run.copyWith(current: index);
      final gameId = run.games[index].game.id;
      await tagging.tagGame(
        gameId,
        onAnalysis: (evaluated, moves) {
          if (state case final now? when now.isRunning && now.current == index) {
            state = now.copyWith(analysing: (evaluated: evaluated, moves: moves));
          }
        },
      );
      final (:added, :themes, :yours, :firstPly) = await _gameTags(gameId);
      final after = state;
      if (after == null) return;
      state = after.copyWith(
        games: after.games.replace(
          index,
          after.games[index].finished(
            added: added,
            themes: themes,
            yours: yours,
            firstPly: firstPly,
          ),
        ),
      );
      ref.invalidate(movesToTagProvider);
      ref.invalidate(autoTagCandidatesProvider);
    }
  }

  /// The tags in [gameId]: Knightly's with their tactics, the user's own, and its first tagged
  /// move.
  Future<({IList<String> added, IList<String?> themes, IList<String> yours, int? firstPly})>
  _gameTags(GameId gameId) async {
    const none = (
      added: IListConst<String>([]),
      themes: IListConst<String?>([]),
      yours: IListConst<String>([]),
      firstPly: null,
    );
    try {
      final userId = ref.read(authControllerProvider)?.user.id;
      if (userId == null) return none;
      final db = await ref.read(knightlyDatabaseProvider.future);
      final rows = await db.query(
        'move_tag',
        columns: ['tag', 'ply', 'auto', 'theme'],
        where: 'gameId = ? AND userId = ?',
        whereArgs: [gameId.value, userId.value],
        orderBy: 'ply',
      );
      return (
        added: [
          for (final row in rows)
            if (row['auto'] == 1) row['tag']! as String,
        ].toIList(),
        themes: [
          for (final row in rows)
            if (row['auto'] == 1) row['theme'] as String?,
        ].toIList(),
        yours: [
          for (final row in rows)
            if (row['auto'] == 0) row['tag']! as String,
        ].toIList(),
        firstPly: rows.firstOrNull?['ply'] as int?,
      );
    } catch (e, st) {
      _logger.warning('Could not read the tags of $gameId', e, st);
      return none;
    }
  }
}
