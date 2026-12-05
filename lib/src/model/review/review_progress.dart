import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// How far the user went through one of their games in the analysis board.
///
/// The best move arrow stays locked until the user has been to the last move: they think about
/// their own moves first. Reaching the last move also makes the game reviewed: +[kGameReviewedXp]
/// XP once, a reviewed game for the achievements and Today's "Review a game".
@immutable
class const ReviewProgress({required final int furthestPly, required final bool unlocked}) {
  /// The share of the game gone through, from 0 to 1, for a game of [lastPly] plies.
  double fraction(int lastPly) =>
      unlocked || lastPly <= 0 ? 1.0 : (furthestPly / lastPly).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      other is ReviewProgress && other.furthestPly == furthestPly && other.unlocked == unlocked;

  @override
  int get hashCode => Object.hash(furthestPly, unlocked);
}

/// The review progress of the signed in user's game; unlocked when signed out (no lock then).
final reviewProgressProvider = AsyncNotifierProvider.autoDispose
    .family<ReviewProgressNotifier, ReviewProgress, GameId>(
      ReviewProgressNotifier.new,
      name: 'ReviewProgressProvider',
    );

class ReviewProgressNotifier(final GameId gameId) extends AsyncNotifier<ReviewProgress> {
  @override
  Future<ReviewProgress> build() async {
    final authUser = ref.watch(authControllerProvider);
    if (authUser == null) return const ReviewProgress(furthestPly: 0, unlocked: true);
    final userId = authUser.user.id.value;
    final db = await ref.watch(knightlyDatabaseProvider.future);
    final rows = await db.query(
      'review_progress',
      where: 'gameId = ? AND userId = ?',
      whereArgs: [gameId.value, userId],
    );
    if (rows.isNotEmpty) {
      return ReviewProgress(
        furthestPly: rows.first['furthestPly']! as int,
        unlocked: rows.first['unlocked'] == 1,
      );
    }
    // A game reviewed before the lock came (with tags) is unlocked.
    final tags = await db.query(
      'move_tag',
      columns: ['ply'],
      where: 'gameId = ? AND userId = ?',
      whereArgs: [gameId.value, userId],
      limit: 1,
    );
    return ReviewProgress(furthestPly: 0, unlocked: tags.isNotEmpty);
  }

  /// The user went to the move at [ply] of the game's main line, which ends at [lastPly].
  ///
  /// Returns whether this unlocked the best move arrow: the user reached the last move, with the
  /// arrow still locked.
  Future<bool> reached(int ply, int lastPly) async {
    // The latest state when known: the moves can come faster than the database.
    final current = state.value ?? await future;
    if (ply <= current.furthestPly) return false;
    final atEnd = ply >= lastPly;
    await _save(ReviewProgress(furthestPly: ply, unlocked: current.unlocked || atEnd));
    if (atEnd) await _reviewed();
    return atEnd && !current.unlocked;
  }

  /// The game was gone through to the end: it's reviewed, which earns XP once.
  Future<void> _reviewed() async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final progression = ref.read(progressionProvider.notifier);
    final db = await ref.read(knightlyDatabaseProvider.future);
    final added = await db.insert('xp_event', {
      'id': 'review:${gameId.value}',
      'userId': authUser.user.id.value,
      'source': 'review',
      'xp': kGameReviewedXp,
      'discipline': Discipline.analysis.name,
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    // The XP, level and the review achievements change, the first time only.
    if (added != 0) await progression.recalculate();
  }

  /// Unlocks the best move arrow before the end of the review ("Show anyway").
  Future<void> unlock() async {
    // The latest state when known: the moves can come faster than the database.
    final current = state.value ?? await future;
    if (current.unlocked) return;
    await _save(ReviewProgress(furthestPly: current.furthestPly, unlocked: true));
  }

  Future<void> _save(ReviewProgress progress) async {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    // At once: the ring follows the moves, the database a moment later.
    state = AsyncData(progress);
    final db = await ref.read(knightlyDatabaseProvider.future);
    await db.insert('review_progress', {
      'gameId': gameId.value,
      'userId': authUser.user.id.value,
      'furthestPly': progress.furthestPly,
      'unlocked': progress.unlocked ? 1 : 0,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
