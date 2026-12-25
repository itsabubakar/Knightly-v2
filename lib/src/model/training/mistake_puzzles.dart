import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/game/game_filter.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('MistakePuzzles');

/// How much better (in winning chances, from -1 to 1) the best move must be than the second best
/// for a mistake to make a puzzle: one clear answer, as in lichess's puzzles.
const kClearBestGap = 0.2;

/// How much worse (in winning chances) than the best a move can be and still be right in a tagged
/// move's puzzle: the size of an inaccuracy on lichess.
const kNearlyAsGood = 0.1;

/// How long the engine checks each mistake for its best two moves.
const kMistakeCheckTime = Duration(seconds: 1);

/// How long the engine looks at a wrong answer to a mistake's puzzle, for its evaluation and the
/// opponent's best answer.
const kWrongMoveCheckTime = Duration(milliseconds: 800);

/// What a move leads to: the evaluation of the position after it (White's), and the opponent's best
/// answer (UCI), null when the game is over.
typedef MoveOutcome = ({CardEval eval, String? reply});

/// How many games the background scan looks through at a time.
const kMistakeScanGamesPerRun = 3;

/// How far back the background scan looks for games.
const kMistakeScanPeriod = Duration(days: 30);

/// A move of the user's that the analysis judges a mistake or a blunder: the [ply] it was played
/// at (the number of moves before it) and the engine's move instead.
typedef MistakeCandidate = ({int ply, String bestUci, MoveJudgement judgement});

/// The user's mistakes and blunders in a game, from its analysis: the moves of [mySide] whose
/// evaluation dropped enough, where the engine preferred another move.
List<MistakeCandidate> findMistakeCandidates({
  required Position initial,
  required List<SanMove> moves,
  required GameEvals evals,
  required Side mySide,
}) {
  final result = <MistakeCandidate>[];
  var position = initial;
  for (var i = 0; i < moves.length && i + 1 < evals.length; i++) {
    final mover = position.turn;
    final before = evals[i];
    final after = evals[i + 1];
    final played = moves[i].move;
    position = position.playUnchecked(played);
    if (mover != mySide || before == null || after == null || before.pv.isEmpty) continue;
    final best = before.pv.first;
    if (best == played.uci) continue;
    final advice = adviseMove(mover: mover, before: before, after: after, bestSan: null);
    if (advice == null) continue;
    if (advice.judgement == MoveJudgement.mistake || advice.judgement == MoveJudgement.blunder) {
      result.add((ply: i, bestUci: best, judgement: advice.judgement));
    }
  }
  return result;
}

/// The one clear answer in a position, from the engine's best two [lines] there: the best move if
/// it's at least [kClearBestGap] better than the second best for the side to move ([turn]); null
/// when several moves are about as good, or the position has a single legal move.
String? clearBestMove(IList<PvData> lines, Side turn) {
  final withMoves = lines.where((line) => line.moves.isNotEmpty).toList();
  if (withMoves.length < 2) return null;
  final best = withMoves[0].winningChances(turn);
  final second = withMoves[1].winningChances(turn);
  return best - second >= kClearBestGap ? withMoves[0].moves.first : null;
}

/// The moves of the engine's [lines] nearly as good as the best for the side to move ([turn]):
/// within [kNearlyAsGood] of it, the best first. Only the best when one move is clearly better.
List<String> goodMoves(IList<PvData> lines, Side turn) {
  final withMoves = lines.where((line) => line.moves.isNotEmpty).toList();
  if (withMoves.isEmpty) return const [];
  final best = withMoves.first.winningChances(turn);
  return [
    for (final line in withMoves)
      if (best - line.winningChances(turn) < kNearlyAsGood) line.moves.first,
  ];
}

/// Finds the user's mistakes in their games and makes them puzzles (training cards): from the
/// games analysed on the phone, and from their recent games, analysed quietly in the background.
final mistakePuzzleServiceProvider = Provider<MistakePuzzleService>(
  MistakePuzzleService.new,
  name: 'MistakePuzzleServiceProvider',
);

class MistakePuzzleService(final Ref ref) {
  bool _scanning = false;

  /// Whether the background scan ran in this session.
  bool _scannedThisSession = false;

  /// Looks through a few of the user's recent games (rapid and slower) for mistakes, once per
  /// session: the games not looked through yet, [kMistakeScanGamesPerRun] at a time.
  ///
  /// [now] looks again even if it already did in this session (the user asked for it). Returns
  /// the number of puzzles made.
  Future<int> scanRecentGames({bool now = false}) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null || _scanning || (_scannedThisSession && !now)) return 0;
    _scanning = true;
    _scannedThisSession = true;
    try {
      final userId = authUser.user.id;
      final db = await ref.read(knightlyDatabaseProvider.future);
      final games = await ref
          .read(gameRepositoryProvider)
          .getUserGames(
            userId,
            max: 30,
            since: DateTime.now().subtract(kMistakeScanPeriod),
            filter: const GameFilterState(
              perfs: ISetConst({Perf.rapid, Perf.classical, Perf.correspondence}),
            ),
          );
      final since = DateTime.now().subtract(kMistakeScanPeriod);
      final scanned = {
        for (final row in await db.query(
          'mistake_scan',
          columns: ['gameId'],
          where: 'userId = ?',
          whereArgs: [userId.value],
        ))
          row['gameId']! as String,
      };
      final toScan = [
        for (final (:game, pov: _) in games)
          if (game.lastMoveAt.isAfter(since) && !scanned.contains(game.id.value)) game.id,
      ].take(kMistakeScanGamesPerRun);
      var found = 0;
      for (final id in toScan) {
        found += await scanGame(id);
      }
      return found;
    } catch (e, st) {
      _logger.warning('Could not look through the recent games', e, st);
      return 0;
    } finally {
      _scanning = false;
    }
  }

  /// Whether the recent games are being looked through.
  bool get isScanning => _scanning;

  /// Makes puzzles of the user's mistakes in the game [gameId]: from Knightly's saved analysis of
  /// it, or from a quick one made now (and saved, for the analysis board). Each mistake is checked
  /// by the engine for one clear answer. Returns the number of puzzles made.
  Future<int> scanGame(GameId gameId, {GameEvals? evals}) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return 0;
    final userId = authUser.user.id;
    final db = await ref.read(knightlyDatabaseProvider.future);
    try {
      final game = await ref.read(gameRepositoryProvider).getGame(gameId);
      final mySide = game.playerSideOf(userId);
      if (mySide == null || game.meta.variant != Variant.standard) {
        await _markScanned(db, userId, gameId, 0);
        return 0;
      }
      final initial = game.steps.first.position;
      final moves = [for (final step in game.steps.skip(1)) step.sanMove!];
      final runner = LocalAnalysisRunner(
        ref: ref,
        gameId: gameId,
        variant: game.meta.variant,
        initial: initial,
        moves: moves,
      );
      var gameEvals = evals ?? (await loadLocalAnalysis(db, gameId))?.evals;
      if (gameEvals == null || gameEvals.length != moves.length + 1) {
        gameEvals = await runner.run(kQuickAnalysisTime, onProgress: (_) {});
        if (gameEvals == null) return 0;
        await saveLocalAnalysis(db, gameId, gameEvals, deep: false);
      }
      final candidates = findMistakeCandidates(
        initial: initial,
        moves: moves,
        evals: gameEvals,
        mySide: mySide,
      );
      var found = 0;
      for (final candidate in candidates) {
        final lines = await runner.bestLines(candidate.ply, searchTime: kMistakeCheckTime);
        if (lines == null) continue;
        final answer = clearBestMove(lines, mySide);
        if (answer == null) continue;
        final best = lines.first;
        await _saveCard(
          db,
          userId,
          game,
          moves,
          initial,
          candidate.ply,
          answer,
          mySide,
          evals: (
            before: _cardEval(gameEvals[candidate.ply]),
            played: _cardEval(gameEvals[candidate.ply + 1]),
            best: (cp: best.mate == null ? best.cp : null, mate: best.mate),
          ),
        );
        found++;
      }
      await _markScanned(db, userId, gameId, found);
      ref.invalidate(trainingSummaryProvider);
      return found;
    } catch (e, st) {
      _logger.warning('Could not look for mistakes in $gameId', e, st);
      return 0;
    }
  }

  /// Makes sure each of the user's tagged [moves] (a game, and the number of moves before the tagged
  /// one) has a puzzle: those the analysis already made one of are kept, the others get one now,
  /// from the engine's best lines in the position. Any move nearly as good as the best is right.
  ///
  /// Returns the ids of the cards, in the order of [moves]; a move the engine couldn't check is
  /// left out. [onReady] is told each one as soon as it's ready: those made already at once.
  Future<List<String>> cardsForMoves(
    List<({GameId gameId, int ply})> moves, {
    void Function(String id)? onReady,
  }) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return const [];
    final userId = authUser.user.id;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final existing = {
      for (final row in await db.query(
        'training_card',
        columns: ['id'],
        where: 'userId = ?',
        whereArgs: [userId.value],
      ))
        row['id']! as String,
    };
    final ids = <String>[];
    final games = <GameId, ExportedGame?>{};
    for (final (:gameId, :ply) in moves) {
      final id = 'mistake:${gameId.value}:$ply';
      if (existing.contains(id)) {
        ids.add(id);
        onReady?.call(id);
        continue;
      }
      try {
        final game = games.containsKey(gameId)
            ? games[gameId]
            : games[gameId] = await ref.read(gameRepositoryProvider).getGame(gameId);
        final mySide = game?.playerSideOf(userId);
        if (game == null || mySide == null || game.meta.variant != Variant.standard) continue;
        final initial = game.steps.first.position;
        final gameMoves = [for (final step in game.steps.skip(1)) step.sanMove!];
        if (ply < 0 || ply >= gameMoves.length) continue;
        final runner = LocalAnalysisRunner(
          ref: ref,
          gameId: gameId,
          variant: game.meta.variant,
          initial: initial,
          moves: gameMoves,
        );
        final lines = await runner.bestLines(ply, multiPv: 3, searchTime: kMistakeCheckTime);
        if (lines == null) continue;
        final good = goodMoves(lines, mySide);
        if (good.isEmpty) continue;
        final evals = (await loadLocalAnalysis(db, gameId))?.evals;
        final best = lines.first;
        await _saveCard(
          db,
          userId,
          game,
          gameMoves,
          initial,
          ply,
          good.first,
          mySide,
          alsoRight: good.skip(1),
          evals: (
            before: evals != null && ply < evals.length ? _cardEval(evals[ply]) : null,
            played: evals != null && ply + 1 < evals.length ? _cardEval(evals[ply + 1]) : null,
            best: (cp: best.mate == null ? best.cp : null, mate: best.mate),
          ),
        );
        existing.add(id);
        ids.add(id);
        onReady?.call(id);
      } catch (e, st) {
        _logger.warning('Could not make a puzzle of $gameId, move $ply', e, st);
      }
    }
    ref.invalidate(trainingSummaryProvider);
    return ids;
  }

  /// What [move] leads to in the position [fen], from the engine: for a wrong answer to a puzzle,
  /// shown without giving the right one away. Null when the move isn't legal there or the engine
  /// said nothing.
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async {
    final position = Chess.fromSetup(Setup.parseFen(fen));
    if (!position.isLegal(move)) return null;
    final after = position.play(move);
    if (after.isCheckmate) {
      // The side to move is mated.
      return (eval: (cp: null, mate: after.turn == Side.white ? -1 : 1), reply: null);
    }
    if (after.isGameOver) return (eval: (cp: 0, mate: null), reply: null);
    final runner = LocalAnalysisRunner(
      ref: ref,
      gameId: const GameId('wrongmov'),
      variant: Variant.standard,
      initial: after,
      moves: const [],
    );
    final best = (await runner.bestLines(
      0,
      multiPv: 1,
      searchTime: kWrongMoveCheckTime,
    ))?.firstOrNull;
    if (best == null) return null;
    return (
      eval: (cp: best.mate == null ? best.cp : null, mate: best.mate),
      reply: best.moves.firstOrNull,
    );
  }

  Future<void> _saveCard(
    Database db,
    UserId userId,
    ExportedGame game,
    List<SanMove> moves,
    Position initial,
    int ply,
    String answer,
    Side mySide, {
    required ({CardEval? before, CardEval? played, CardEval? best}) evals,
    Iterable<String> alsoRight = const [],
  }) async {
    var position = initial;
    for (var i = 0; i < ply; i++) {
      position = position.playUnchecked(moves[i].move);
    }
    final opponent = game.playerOf(mySide.opposite);
    final name = opponent.user?.name ?? opponent.name ?? 'Anonymous';
    await saveTrainingCard(
      db,
      userId: userId,
      id: 'mistake:${game.id}:$ply',
      kind: TrainingKind.mistake,
      sourceId: game.id.value,
      fen: position.fen,
      answer: answer,
      path: [for (final move in moves.take(ply)) move.move.uci],
      orientation: mySide,
      title: 'vs $name, move ${ply ~/ 2 + 1}',
      played: moves[ply].move.uci,
      beforeEval: evals.before,
      playedEval: evals.played,
      bestEval: evals.best,
      alsoRight: alsoRight,
    );
  }

  static CardEval? _cardEval(PositionEval? eval) =>
      eval == null ? null : (cp: eval.mate == null ? eval.cp : null, mate: eval.mate);

  Future<void> _markScanned(Database db, UserId userId, GameId gameId, int found) =>
      db.insert('mistake_scan', {
        'gameId': gameId.value,
        'userId': userId.value,
        'scannedAt': DateTime.now().millisecondsSinceEpoch,
        'found': found,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
}
