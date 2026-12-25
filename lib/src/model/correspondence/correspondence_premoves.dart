import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The premoves saved for a correspondence game going on: lines from [fen], the position with the
/// opponent to move, each starting with their move and ending with the user's, as UCI.
///
/// Knightly keeps them on the phone (in its database, which the background check reads too) and
/// plays them through the Board API: lichess's own premoves ("forecasts") need the official app's
/// sign-in.
typedef CorrespondencePremoves = ({String fen, IList<IList<String>> lines});

/// What the move menu of the analysis board offers on a move of a correspondence game going on.
enum PremoveMenuKind() {
  /// Save the line to the move as a premove.
  save,

  /// Remove the saved line the move is in.
  remove,

  /// On the user's move: play the line's first move now, and save the rest.
  playAndSave,
}

/// A premove action of the move menu, with its label and what it does in words.
typedef PremoveMenuAction = ({PremoveMenuKind kind, String label, String detail});

/// A move list whose moves can be saved as premoves: the analysis board of a correspondence game
/// going on.
abstract class PremoveMenuNotifier() {
  /// What the move menu offers on the move at [path], if anything.
  PremoveMenuAction? premoveActionAt(UciPath path);

  /// Does what [premoveActionAt] offers on the move at [path].
  Future<void> applyPremoveAction(UciPath path);
}

String _key(GameId id) => 'premoves:${id.value}';

/// The premoves saved for the game [id], if any.
Future<CorrespondencePremoves?> readPremoves(Database db, GameId id) async {
  final rows = await db.query('kv', where: 'key = ?', whereArgs: [_key(id)], limit: 1);
  if (rows.isEmpty) return null;
  try {
    final json = jsonDecode(rows.first['value']! as String) as Map<String, dynamic>;
    final lines = [
      for (final line in json['lines'] as List<dynamic>)
        (line as List<dynamic>).cast<String>().toIList(),
    ].toIList();
    return lines.isEmpty ? null : (fen: json['fen'] as String, lines: lines);
  } catch (_) {
    return null;
  }
}

/// Saves [premoves] for the game [id]; none (null or no lines) removes them.
Future<void> savePremoves(Database db, GameId id, CorrespondencePremoves? premoves) async {
  if (premoves == null || premoves.lines.isEmpty) {
    await db.delete('kv', where: 'key = ?', whereArgs: [_key(id)]);
    return;
  }
  await db.insert('kv', {
    'key': _key(id),
    'value': jsonEncode({
      'fen': premoves.fen,
      'lines': [for (final line in premoves.lines) line.toList()],
    }),
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

/// The premoves saved for the game [id], for the game screen (its badge); read again when saved.
final savedPremovesProvider = FutureProvider.autoDispose.family<CorrespondencePremoves?, GameId>((
  Ref ref,
  GameId id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  return await readPremoves(db, id);
}, name: 'SavedPremovesProvider');

/// [move] in [position] in words with its number, as the notifications and the move menu say it:
/// "12. Bxf6", "11…Kg6".
String numberedSan(Position position, Move move) {
  final (_, san) = position.makeSan(move);
  final number = position.fullmoves;
  return position.turn == Side.white ? '$number. $san' : '$number…$san';
}

/// The premove to play now that the opponent has moved, the board being [board] (its pieces, as
/// in a FEN) with [turn] to move: the user's [reply], the moves in words, and the premoves left
/// after it (null: none). Null when no saved line starts with the opponent's move: they're then
/// dropped.
({Move reply, String theirMove, String replyMove, CorrespondencePremoves? rest})? premoveFor(
  CorrespondencePremoves saved, {
  required String board,
  required Side turn,
}) {
  final Position start;
  try {
    start = Chess.fromSetup(Setup.parseFen(saved.fen));
  } catch (_) {
    return null;
  }
  for (final line in saved.lines) {
    if (line.length < 2) continue;
    final theirs = Move.parse(line[0]);
    if (theirs == null || !start.isLegal(theirs)) continue;
    final after = start.play(theirs);
    if (after.board.fen != board || after.turn != turn) continue;
    final reply = Move.parse(line[1]);
    if (reply == null || !after.isLegal(reply)) return null;
    final next = after.play(reply);
    final rest = [
      for (final other in saved.lines)
        if (other.length > 2 && other[0] == line[0] && other[1] == line[1]) other.sublist(2),
    ].toIList();
    return (
      reply: reply,
      theirMove: numberedSan(start, theirs),
      replyMove: numberedSan(after, reply),
      rest: rest.isEmpty ? null : (fen: next.fen, lines: rest),
    );
  }
  return null;
}

/// The opponent's [move] from the position of [saved], in words ("11…Rh8"), for saying it wasn't
/// one of the premoves; null if it can't be read.
String? opponentMoveFrom(CorrespondencePremoves saved, Move move) {
  try {
    final start = Chess.fromSetup(Setup.parseFen(saved.fen));
    return start.isLegal(move) ? numberedSan(start, move) : null;
  } catch (_) {
    return null;
  }
}
