import 'dart:async';
import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/account/ongoing_games_notifier.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';
import 'package:lichess_mobile/src/model/scouting/scouting.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:logging/logging.dart';

final _logger = Logger('Scout');

/// Whether one of [games] (the user's ongoing games) is against [player].
bool isPlayingAgainst(IList<OngoingGame> games, UserId player) =>
    games.any((game) => game.opponent?.id == player);

/// Whether the user may scout [player]: not while they have a game on against them, live or
/// correspondence. An error when the ongoing games can't be loaded: no scouting then either.
final scoutAllowedProvider = FutureProvider.autoDispose.family<bool, UserId>((ref, player) async {
  final games = await ref.watch(ongoingGamesProvider.future);
  return !isPlayingAgainst(games, player);
}, name: 'ScoutAllowedProvider');

/// Where a scout is.
enum ScoutStage() {
  /// Checking the user's ongoing games.
  checking,

  /// Fetching the player's games.
  fetching,

  /// The report is shown (the phone may still be analysing).
  ready,

  /// The user has a game on against the player: nothing is shown.
  playing,

  /// The ongoing games couldn't be checked: nothing is shown.
  cantCheck,

  /// The games couldn't be fetched.
  failed,
}

@immutable
class const ScoutState({
  required final ScoutStage stage,
  required final ScoutSettings settings,

  /// The games read so far (the variants and games against the computer included).
  final int fetched = 0,
  final IList<ScoutGame> games = const IListConst([]),
  final ScoutReport? report,

  /// The games the phone analyses, and how many it has.
  final int phoneTotal = 0,
  final int phoneDone = 0,
  final bool analysing = false,
}) {
  ScoutState copyWith({
    ScoutStage? stage,
    ScoutSettings? settings,
    int? fetched,
    IList<ScoutGame>? games,
    ScoutReport? report,
    int? phoneTotal,
    int? phoneDone,
    bool? analysing,
  }) => ScoutState(
    stage: stage ?? this.stage,
    settings: settings ?? this.settings,
    fetched: fetched ?? this.fetched,
    games: games ?? this.games,
    report: report ?? this.report,
    phoneTotal: phoneTotal ?? this.phoneTotal,
    phoneDone: phoneDone ?? this.phoneDone,
    analysing: analysing ?? this.analysing,
  );
}

/// A scout of a player, from the settings saved when it starts: checks the user isn't playing
/// them, fetches their games, works out the report, then lets the phone analyse the games lichess
/// hasn't (the report updating after each one).
final scoutControllerProvider = NotifierProvider.autoDispose
    .family<ScoutController, ScoutState, UserId>(ScoutController.new, name: 'ScoutController');

class ScoutController(final UserId player) extends Notifier<ScoutState> {
  /// Each start counts one more: the work of an earlier start stops.
  int _run = 0;
  LocalAnalysisRunner? _runner;

  @override
  ScoutState build() {
    ref.onDispose(() => _runner?.cancel());
    // A game against them starting while the scout is open closes it.
    ref.listen(ongoingGamesProvider, (_, games) {
      if (games.value case final games? when isPlayingAgainst(games, player)) {
        _stop();
        state = ScoutState(stage: .playing, settings: state.settings);
      }
    });
    final settings = ref.read(scoutSettingsProvider);
    Future.microtask(() => _start(settings));
    return ScoutState(stage: .checking, settings: settings);
  }

  /// Scouts again with [settings] (the setup changed).
  Future<void> restart(ScoutSettings settings) => _start(settings);

  /// Stops the phone's analysis; the games it has analysed stay in the report.
  void stopAnalysis() {
    _runner?.cancel();
    state = state.copyWith(analysing: false);
  }

  void _stop() {
    _run++;
    _runner?.cancel();
  }

  Future<void> _start(ScoutSettings settings) async {
    _stop();
    final run = _run;
    bool current() => ref.mounted && run == _run;
    state = ScoutState(stage: .checking, settings: settings);

    try {
      final games = await ref.refresh(ongoingGamesProvider.future);
      if (!current()) return;
      if (isPlayingAgainst(games, player)) {
        state = ScoutState(stage: .playing, settings: settings);
        return;
      }
    } catch (e) {
      _logger.warning('Could not check the ongoing games', e);
      if (current()) state = ScoutState(stage: .cantCheck, settings: settings);
      return;
    }

    state = state.copyWith(stage: .fetching);
    final games = <ScoutGame>[];
    try {
      var fetched = 0;
      await for (final json in _fetch(settings)) {
        if (!current()) return;
        fetched++;
        if (ScoutGame.fromServerJson(json, player) case final game?) games.add(game);
        if (fetched % 10 == 0) state = state.copyWith(fetched: fetched);
      }
      if (!current()) return;
      state = state.copyWith(
        stage: .ready,
        fetched: fetched,
        games: games.lock,
        report: scoutReport(games),
      );
    } catch (e) {
      _logger.warning('Could not fetch the games of $player', e);
      if (current()) state = ScoutState(stage: .failed, settings: settings);
      return;
    }

    if (settings.phoneAnalysis) await _analyse(run, settings.phoneGames);
  }

  /// The games of the player, as json objects, as they arrive.
  Stream<Map<String, dynamic>> _fetch(ScoutSettings settings) async* {
    final request = http.Request(
      'GET',
      lichessUri('/api/games/user/${player.value}', {
        'max': '${settings.games}',
        'perfType': settings.speed.speeds.map((speed) => speed.name).join(','),
        'moves': 'true',
        // The clock after each move: how they use their time.
        'clocks': 'true',
        'evals': 'true',
        'accuracy': 'true',
        'opening': 'true',
        'division': 'true',
      }),
    )..headers['Accept'] = 'application/x-ndjson';
    final response = await ref.read(lichessClientProvider).send(request);
    if (response.statusCode >= 400) {
      throw http.ClientException('Status ${response.statusCode}', request.url);
    }
    await for (final line
        in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      yield jsonDecode(line) as Map<String, dynamic>;
    }
  }

  /// Analyses on the phone, most recent first, up to [max] of the games lichess hasn't analysed.
  /// An analysis already on the phone (an earlier scout, or the analysis board) is used as it is.
  Future<void> _analyse(int run, int max) async {
    bool current() => ref.mounted && run == _run;
    final todo = state.games.where((game) => game.analysis == null).take(max).toList();
    if (todo.isEmpty) return;
    state = state.copyWith(phoneTotal: todo.length, phoneDone: 0, analysing: true);
    final db = await ref.read(knightlyDatabaseProvider.future);

    for (final game in todo) {
      if (!current() || !state.analysing) return;
      final positions = positionsOf(game.moves);
      final moves = [
        for (var i = 1; i < positions.length; i++)
          SanMove(game.moves[i - 1], positions[i - 1].parseSan(game.moves[i - 1])!),
      ];
      try {
        var evals = (await loadLocalAnalysis(db, game.id))?.evals;
        if (evals == null || evals.length != positions.length || evals.contains(null)) {
          final runner = LocalAnalysisRunner(
            ref: ref,
            gameId: game.id,
            variant: Variant.standard,
            initial: Chess.initial,
            moves: moves,
          );
          _runner = runner;
          evals = await runner.run(kQuickAnalysisTime, onProgress: (_) {});
          if (evals == null || !current()) return;
          await saveLocalAnalysis(db, game.id, evals, deep: false);
        }
        if (!current()) return;
        final complete = evals.nonNulls.toList();
        final games = complete.length == positions.length && positions.length > 1
            ? state.games
                  .map(
                    (g) => g.id == game.id
                        ? g.withAnalysis(phoneAnalysisOf(positions, complete, side: g.side))
                        : g,
                  )
                  .toIList()
            : state.games;
        state = state.copyWith(
          games: games,
          report: scoutReport(games),
          phoneDone: state.phoneDone + 1,
        );
      } catch (e) {
        // The engine couldn't run: what's analysed stays.
        _logger.warning('Could not analyse ${game.id}', e);
        if (current()) state = state.copyWith(analysing: false);
        return;
      }
    }
    if (current()) state = state.copyWith(analysing: false);
  }
}
