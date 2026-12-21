import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The XP for a tagged move.
const kMoveTaggedXp = 5;

/// The XP for a reviewed game: one gone through to its last move on the analysis board.
const kGameReviewedXp = 20;

/// What identifies a reviewed game in the lists: its opponent, date, the user's side and its
/// length in plies (null when not known: games reviewed before it was kept).
typedef ReviewedGameInfo = ({
  GameId gameId,
  String opponent,
  DateTime playedAt,
  Side orientation,
  int? plies,
});

/// A tagged move.
typedef MoveTag = ({int ply, String san, String tagId});

/// The review of one of the user's games: its tagged moves and its game tags (the user's verdict on
/// the whole game).
@immutable
class const GameReviewState({
  required final IList<MoveTag> tags,
  final ISet<String> verdicts = const ISetConst({}),

  /// The tags Knightly put (auto tagging), by [autoKey]: the tactic's theme and why.
  final IMap<String, AutoTagNote> auto = const IMapConst({}),
}) {
  /// The tags of the move at [ply].
  ISet<String> tagsAt(int ply) =>
      tags.where((tag) => tag.ply == ply).map((tag) => tag.tagId).toISet();

  /// What Knightly said of the tag [tagId] it put on the move at [ply]; null for the user's tags.
  AutoTagNote? autoAt(int ply, String tagId) => auto[autoKey(ply, tagId)];
}

/// What Knightly said of a tag it put: the [theme] of a missed tactic (a `TacticTheme` name) and
/// the [reason].
typedef AutoTagNote = ({String? theme, String reason});

/// The key of a move's tag in [GameReviewState.auto].
String autoKey(int ply, String tagId) => '$ply:$tagId';

/// The review of the signed in user's game; empty when signed out.
final gameReviewProvider = AsyncNotifierProvider.autoDispose
    .family<GameReviewNotifier, GameReviewState, GameId>(
      GameReviewNotifier.new,
      name: 'GameReviewProvider',
    );

class GameReviewNotifier(final GameId gameId) extends AsyncNotifier<GameReviewState> {
  @override
  Future<GameReviewState> build() async {
    final authUser = ref.watch(authControllerProvider);
    if (authUser == null) return const GameReviewState(tags: IListConst([]));
    final db = await ref.watch(knightlyDatabaseProvider.future);
    return await _read(db, authUser.user.id);
  }

  /// Puts [tagId] on the move at [ply], or removes it, with its XP.
  Future<void> toggleTag({
    required int ply,
    required String san,
    required String tagId,
    required ReviewedGameInfo info,
  }) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final userId = authUser.user.id;
    // Read before the first await: the sheet may be closed, and this provider disposed, meanwhile.
    final progression = ref.read(progressionProvider.notifier);
    final tagList = ref.read(tagListProvider.notifier);
    final discipline = tagList.byId(tagId)?.discipline;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final eventId = 'tag:$gameId:$ply:$tagId';
    final isTagged = (await future).tagsAt(ply).contains(tagId);
    await db.transaction((txn) async {
      // Changing Knightly's tags on a move makes them the user's: those kept get their XP.
      final autoTags = [
        for (final row in await txn.query(
          'move_tag',
          columns: ['tag'],
          where: 'gameId = ? AND userId = ? AND ply = ? AND auto = 1',
          whereArgs: [gameId.value, userId.value, ply],
        ))
          row['tag']! as String,
      ];
      if (autoTags.isNotEmpty) {
        await txn.update(
          'move_tag',
          {'auto': 0, 'theme': null, 'reason': null},
          where: 'gameId = ? AND userId = ? AND ply = ? AND auto = 1',
          whereArgs: [gameId.value, userId.value, ply],
        );
        for (final kept in autoTags) {
          if (kept == tagId) continue;
          await txn.insert('xp_event', {
            'id': 'tag:$gameId:$ply:$kept',
            'userId': userId.value,
            'source': 'tag',
            'xp': kMoveTaggedXp,
            'discipline': tagList.byId(kept)?.discipline?.name,
            'createdAt': DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      if (isTagged) {
        await txn.delete(
          'move_tag',
          where: 'gameId = ? AND userId = ? AND ply = ? AND tag = ?',
          whereArgs: [gameId.value, userId.value, ply, tagId],
        );
        await txn.delete(
          'xp_event',
          where: 'id = ? AND userId = ?',
          whereArgs: [eventId, userId.value],
        );
      } else {
        await _saveInfo(txn, userId, info);
        await txn.insert('move_tag', {
          'gameId': gameId.value,
          'userId': userId.value,
          'ply': ply,
          'san': san,
          'tag': tagId,
          'createdAt': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.insert('xp_event', {
          'id': eventId,
          'userId': userId.value,
          'source': 'tag',
          'xp': kMoveTaggedXp,
          'discipline': discipline?.name,
          'createdAt': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    await _afterChange(db, userId, progression);
  }

  /// Puts the game tag [tagId] on the game, or removes it. Game tags earn no XP: they're the
  /// user's verdict, not work done.
  Future<void> toggleVerdict({required String tagId, required ReviewedGameInfo info}) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final userId = authUser.user.id;
    final progression = ref.read(progressionProvider.notifier);
    final db = await ref.read(knightlyDatabaseProvider.future);
    final isTagged = (await future).verdicts.contains(tagId);
    await db.transaction((txn) async {
      if (isTagged) {
        await txn.delete(
          'game_verdict',
          where: 'gameId = ? AND userId = ? AND tag = ?',
          whereArgs: [gameId.value, userId.value, tagId],
        );
      } else {
        await _saveInfo(txn, userId, info);
        await txn.insert('game_verdict', {
          'gameId': gameId.value,
          'userId': userId.value,
          'tag': tagId,
          'createdAt': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    await _afterChange(db, userId, progression);
  }

  Future<void> _saveInfo(Transaction txn, UserId userId, ReviewedGameInfo info) async {
    await txn.insert('game_review', {
      'gameId': gameId.value,
      'userId': userId.value,
      'opponent': info.opponent,
      'playedAt': info.playedAt.millisecondsSinceEpoch,
      'orientation': info.orientation.name,
      'note': '',
      'plies': info.plies,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    // A game reviewed before its length was kept gets it now.
    if (info.plies != null) {
      await txn.update(
        'game_review',
        {'plies': info.plies},
        where: 'gameId = ? AND userId = ? AND plies IS NULL',
        whereArgs: [gameId.value, userId.value],
      );
    }
  }

  Future<void> _afterChange(Database db, UserId userId, ProgressionNotifier progression) async {
    if (ref.mounted) ref.invalidate(reviewedGamesProvider);
    // The XP, level and the review achievements change.
    await progression.recalculate();
    if (!ref.mounted) return;
    state = AsyncData(await _read(db, userId));
  }

  Future<GameReviewState> _read(Database db, UserId userId) async {
    final tags = await db.query(
      'move_tag',
      where: 'gameId = ? AND userId = ?',
      whereArgs: [gameId.value, userId.value],
      orderBy: 'ply',
    );
    final verdicts = await db.query(
      'game_verdict',
      columns: ['tag'],
      where: 'gameId = ? AND userId = ?',
      whereArgs: [gameId.value, userId.value],
    );
    return GameReviewState(
      tags: [
        for (final row in tags)
          (ply: row['ply']! as int, san: row['san']! as String, tagId: row['tag']! as String),
      ].toIList(),
      verdicts: {for (final row in verdicts) row['tag']! as String}.toISet(),
      auto: {
        for (final row in tags)
          if (row['auto'] == 1)
            autoKey(row['ply']! as int, row['tag']! as String): (
              theme: row['theme'] as String?,
              reason: (row['reason'] as String?) ?? '',
            ),
      }.lock,
    );
  }
}

/// A game in the list of reviewed games, with its game tags ([verdicts]).
typedef ReviewedGame = ({ReviewedGameInfo info, IList<MoveTag> tags, ISet<String> verdicts});

/// The games the signed in user tagged or reviewed, most recently played first.
final reviewedGamesProvider = FutureProvider.autoDispose<IList<ReviewedGame>>((Ref ref) async {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) return const IListConst([]);
  final userId = authUser.user.id.value;
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final games = await db.query(
    'game_review',
    where: 'userId = ?',
    whereArgs: [userId],
    orderBy: 'playedAt DESC',
  );
  final tags = await db.query('move_tag', where: 'userId = ?', whereArgs: [userId], orderBy: 'ply');
  final verdicts = await db.query('game_verdict', where: 'userId = ?', whereArgs: [userId]);
  return [
    for (final game in games)
      // A game whose tags were all removed is not reviewed anymore.
      if (tags.any((tag) => tag['gameId'] == game['gameId']) ||
          verdicts.any((verdict) => verdict['gameId'] == game['gameId']))
        (
          info: (
            gameId: GameId(game['gameId']! as String),
            opponent: game['opponent']! as String,
            playedAt: DateTime.fromMillisecondsSinceEpoch(game['playedAt']! as int),
            orientation: Side.values.byName(game['orientation']! as String),
            plies: game['plies'] as int?,
          ),
          tags: [
            for (final tag in tags)
              if (tag['gameId'] == game['gameId'])
                (ply: tag['ply']! as int, san: tag['san']! as String, tagId: tag['tag']! as String),
          ].toIList(),
          verdicts: {
            for (final verdict in verdicts)
              if (verdict['gameId'] == game['gameId']) verdict['tag']! as String,
          }.toISet(),
        ),
  ].toIList();
}, name: 'ReviewedGamesProvider');
