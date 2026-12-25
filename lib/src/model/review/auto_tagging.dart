import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/game/game_filter.dart';
import 'package:lichess_mobile/src/model/game/game_repository.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis_runner.dart';
import 'package:lichess_mobile/src/model/review/auto_tagger.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('AutoTagging');

/// Who tags the user's games: the user, or Knightly.
enum TagMode() {
  myself,
  automatically,
}

/// The auto tagging settings: the [mode], the tags Knightly leaves to the user ([off]), and whether
/// a missed tactic's tag names the tactic ([nameTactic]: "Missed tactic · fork").
typedef AutoTagSettings = ({TagMode mode, ISet<String> off, bool nameTactic});

const kAutoTagSettingsKey = 'knightly.autoTag';

const _defaultSettings = (mode: TagMode.myself, off: ISetConst(<String>{}), nameTactic: true);

final autoTagSettingsProvider = NotifierProvider<AutoTagSettingsNotifier, AutoTagSettings>(
  AutoTagSettingsNotifier.new,
  name: 'AutoTagSettingsProvider',
);

class AutoTagSettingsNotifier() extends Notifier<AutoTagSettings> {
  @override
  AutoTagSettings build() {
    final raw = LichessBinding.instance.sharedPreferences.getString(kAutoTagSettingsKey);
    if (raw == null) return _defaultSettings;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return (
        mode: TagMode.values.asNameMap()[json['mode']] ?? TagMode.myself,
        off: [for (final id in (json['off'] as List<dynamic>? ?? const [])) id as String].toISet(),
        nameTactic: json['nameTactic'] as bool? ?? true,
      );
    } catch (_) {
      return _defaultSettings;
    }
  }

  Future<void> setMode(TagMode mode) =>
      _save((mode: mode, off: state.off, nameTactic: state.nameTactic));

  /// Lets Knightly put [tagId] on moves, or leaves it to the user.
  Future<void> setTagOn(String tagId, bool on) => _save((
    mode: state.mode,
    off: on ? state.off.remove(tagId) : state.off.add(tagId),
    nameTactic: state.nameTactic,
  ));

  Future<void> setNameTactic(bool on) => _save((mode: state.mode, off: state.off, nameTactic: on));

  Future<void> _save(AutoTagSettings settings) async {
    state = settings;
    await LichessBinding.instance.sharedPreferences.setString(
      kAutoTagSettingsKey,
      jsonEncode({
        'mode': settings.mode.name,
        'off': settings.off.toList(),
        'nameTactic': settings.nameTactic,
      }),
    );
  }
}

/// The tag shown for a move Knightly tagged: "Missed tactic · fork" when the tactic is named.
String autoTagLabel(String label, String? theme, {required bool nameTactic}) {
  final named = theme == null ? null : TacticTheme.values.asNameMap()[theme]?.label;
  return nameTactic && named != null ? '$label · ${named.toLowerCase()}' : label;
}

/// How far back the user's games are tagged, the first time and then.
const kAutoTagPeriod = Duration(days: 30);

/// How many games are tagged at a time in the background.
const kAutoTagGamesPerRun = 3;

/// How long the engine looks at each mistake's position, before it and after it.
const kAutoTagCheckTime = Duration(milliseconds: 800);

/// The speeds whose games are tagged: not bullet, too fast for its mistakes to say much.
const kAutoTagPerfs = ISetConst({Perf.blitz, Perf.rapid, Perf.classical, Perf.correspondence});

/// Where tagging the user's games has got to: [done] of [total] games, and the tags put so far by
/// tag id.
typedef AutoTagProgress = ({int done, int total, IMap<String, int> found});

final autoTaggingProvider = Provider<AutoTagging>(AutoTagging.new, name: 'AutoTaggingProvider');

/// The games Knightly is tagging now.
final taggingGamesProvider = NotifierProvider<TaggingGames, ISet<GameId>>(
  TaggingGames.new,
  name: 'TaggingGamesProvider',
);

class TaggingGames() extends Notifier<ISet<GameId>> {
  @override
  ISet<GameId> build() => const ISetConst({});

  void _start(GameId id) => state = state.add(id);

  void _end(GameId id) => state = state.remove(id);
}

/// Whether Knightly has tagged the signed in user's game [id] already.
final isGameAutoTaggedProvider = FutureProvider.autoDispose.family<bool, GameId>((
  Ref ref,
  GameId id,
) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return false;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'auto_tag_scan',
    columns: ['gameId'],
    where: 'gameId = ? AND userId = ?',
    whereArgs: [id.value, authUser.user.id.value],
    limit: 1,
  );
  return rows.isNotEmpty;
}, name: 'IsGameAutoTaggedProvider');

/// Tags the user's mistakes in their games, when they let Knightly tag them: each game is analysed
/// on the phone (or its saved analysis used), and each mistake gets the tags [autoTagsOf] finds.
class AutoTagging(final Ref ref) {
  bool _running = false;

  /// Whether games are being tagged.
  bool get isRunning => _running;

  /// The user's games of the last [kAutoTagPeriod] not tagged yet: [max] at most, the latest
  /// first.
  Future<List<GameId>> gamesToTag({int max = 50}) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return const [];
    final userId = authUser.user.id;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final since = DateTime.now().subtract(kAutoTagPeriod);
    final games = await ref
        .read(gameRepositoryProvider)
        .getUserGames(
          userId,
          max: max,
          since: since,
          filter: const GameFilterState(perfs: kAutoTagPerfs),
        );
    final tagged = {
      for (final row in await db.query(
        'auto_tag_scan',
        columns: ['gameId'],
        where: 'userId = ?',
        whereArgs: [userId.value],
      ))
        row['gameId']! as String,
    };
    return [
      for (final (:game, pov: _) in games)
        if (game.lastMoveAt.isAfter(since) && !tagged.contains(game.id.value)) game.id,
    ];
  }

  /// Tags the user's games not tagged yet ([gamesToTag]), [max] at most, telling [onProgress] as it
  /// goes. Does nothing unless the user lets Knightly tag ([TagMode.automatically]), or when
  /// already running. Returns the number of tags put.
  Future<int> tagRecentGames({
    int max = kAutoTagGamesPerRun,
    void Function(AutoTagProgress)? onProgress,
  }) async {
    if (_running || ref.read(autoTagSettingsProvider).mode != TagMode.automatically) return 0;
    _running = true;
    try {
      final ids = (await gamesToTag()).take(max).toList();
      final found = <String, int>{};
      onProgress?.call((done: 0, total: ids.length, found: found.lock));
      for (final (index, id) in ids.indexed) {
        for (final tagId in await tagGame(id)) {
          found[tagId] = (found[tagId] ?? 0) + 1;
        }
        onProgress?.call((done: index + 1, total: ids.length, found: found.lock));
      }
      return found.values.fold<int>(0, (sum, n) => sum + n);
    } catch (e, st) {
      _logger.warning('Could not tag the recent games', e, st);
      return 0;
    } finally {
      _running = false;
    }
  }

  /// Tags the user's game [gameId] once its computer analysis is made, when they let Knightly tag
  /// ([TagMode.automatically]) and it isn't tagged nor being tagged yet. Returns the ids of the
  /// tags put.
  Future<List<String>> tagAnalysedGame(GameId gameId) async {
    if (ref.read(autoTagSettingsProvider).mode != TagMode.automatically ||
        ref.read(taggingGamesProvider).contains(gameId) ||
        await ref.read(isGameAutoTaggedProvider(gameId).future)) {
      return const [];
    }
    return await tagGame(gameId);
  }

  /// Tags the user's mistakes in the game [gameId], again if it was tagged: Knightly's earlier tags
  /// are replaced, the user's own are kept, and a move the user tagged isn't tagged by Knightly.
  /// Returns the ids of the tags put. [onAnalysis] is told how far the analysis of a game not
  /// analysed yet has got: the moves evaluated, of the game's.
  Future<List<String>> tagGame(
    GameId gameId, {
    void Function(int evaluated, int moves)? onAnalysis,
  }) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return const [];
    final userId = authUser.user.id;
    final settings = ref.read(autoTagSettingsProvider);
    final enabled = {
      for (final id in kAutoTagIds)
        if (!settings.off.contains(id)) id,
    };
    final db = await ref.read(knightlyDatabaseProvider.future);
    final tagging = ref.read(taggingGamesProvider.notifier);
    tagging._start(gameId);
    try {
      final game = await ref.read(gameRepositoryProvider).getGame(gameId);
      final mySide = game.playerSideOf(userId);
      if (mySide == null || game.meta.variant != Variant.standard) {
        await _markTagged(db, userId, gameId, 0);
        return const [];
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
      var evals = (await loadLocalAnalysis(db, gameId))?.evals;
      if (evals == null || evals.length != moves.length + 1) {
        evals = await runner.run(
          kQuickAnalysisTime,
          onProgress: (evals) =>
              onAnalysis?.call(evals.where((eval) => eval != null).length, moves.length + 1),
        );
        if (evals == null) return const [];
        await saveLocalAnalysis(db, gameId, evals, deep: false);
      }
      final candidates = findMistakeCandidates(
        initial: initial,
        moves: moves,
        evals: evals,
        mySide: mySide,
      );
      // The moves the user tagged (by the number of moves up to and including them).
      final userTagged = {
        for (final row in await db.query(
          'move_tag',
          columns: ['ply'],
          where: 'gameId = ? AND userId = ? AND auto = 0',
          whereArgs: [gameId.value, userId.value],
        ))
          row['ply']! as int,
      };
      final rows = <Map<String, Object?>>[];
      for (final candidate in candidates) {
        final ply = candidate.ply;
        if (userTagged.contains(ply + 1)) continue;
        var before = initial;
        for (var i = 0; i < ply; i++) {
          before = before.playUnchecked(moves[i].move);
        }
        final best = (await runner.bestLines(
          ply,
          multiPv: 1,
          searchTime: kAutoTagCheckTime,
        ))?.firstOrNull;
        final reply = (await runner.bestLines(
          ply + 1,
          multiPv: 1,
          searchTime: kAutoTagCheckTime,
        ))?.firstOrNull;
        final mate = best?.mate;
        final tags = autoTagsOf((
          before: before,
          played: moves[ply].move,
          bestLine: best?.moves.toList() ?? evals[ply]?.pv ?? const [],
          replyLine: reply?.moves.toList() ?? evals[ply + 1]?.pv ?? const [],
          bestMates: mate != null && (mySide == Side.white ? mate > 0 : mate < 0),
          ply: ply,
          clockLeft: game.clocks?.elementAtOrNull(ply),
          initialTime: game.meta.clock?.initial,
        ), enabled: enabled);
        for (final tag in tags) {
          rows.add({
            'gameId': gameId.value,
            'userId': userId.value,
            'ply': ply + 1,
            'san': moves[ply].san,
            'tag': tag.tagId,
            // When the game was played: the tag belongs to that week and month.
            'createdAt': game.meta.createdAt.millisecondsSinceEpoch,
            'auto': 1,
            'theme': tag.theme?.name,
            'reason': tag.reason,
          });
        }
      }
      final opponent = game.playerOf(mySide.opposite);
      await db.transaction((txn) async {
        await txn.delete(
          'move_tag',
          where: 'gameId = ? AND userId = ? AND auto = 1',
          whereArgs: [gameId.value, userId.value],
        );
        if (rows.isNotEmpty) {
          await txn.insert('game_review', {
            'gameId': gameId.value,
            'userId': userId.value,
            'opponent': opponent.user?.name ?? opponent.name ?? 'Anonymous',
            'playedAt': game.meta.createdAt.millisecondsSinceEpoch,
            'orientation': mySide.name,
            'note': '',
            'plies': moves.length,
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        for (final row in rows) {
          await txn.insert('move_tag', row, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      });
      await _markTagged(db, userId, gameId, rows.length);
      ref.invalidate(reviewedGamesProvider);
      ref.invalidate(gameReviewProvider(gameId));
      return [for (final row in rows) row['tag']! as String];
    } catch (e, st) {
      _logger.warning('Could not tag $gameId', e, st);
      return const [];
    } finally {
      tagging._end(gameId);
    }
  }

  Future<void> _markTagged(Database db, UserId userId, GameId gameId, int found) async {
    await db.insert('auto_tag_scan', {
      'gameId': gameId.value,
      'userId': userId.value,
      'taggedAt': DateTime.now().millisecondsSinceEpoch,
      'found': found,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    ref.invalidate(isGameAutoTaggedProvider(gameId));
  }
}

/// What Knightly said of each tag it put on the user's moves, by [autoNoteKey].
final autoTagNotesProvider = FutureProvider.autoDispose<IMap<String, AutoTagNote>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IMapConst({});
  // Read again when the tags change.
  await ref.watch(reviewedGamesProvider.future);
  final db = await ref.watch(knightlyDatabaseProvider.future);
  return {
    for (final row in await db.query(
      'move_tag',
      columns: ['gameId', 'ply', 'tag', 'theme', 'reason'],
      where: 'userId = ? AND auto = 1',
      whereArgs: [authUser.user.id.value],
    ))
      autoNoteKey(row['gameId']! as String, row['ply']! as int, row['tag']! as String): (
        theme: row['theme'] as String?,
        reason: (row['reason'] as String?) ?? '',
      ),
  }.lock;
}, name: 'AutoTagNotesProvider');

/// The key of a tag in [autoTagNotesProvider].
String autoNoteKey(String gameId, int ply, String tagId) => '$gameId:$ply:$tagId';
