import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:logging/logging.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _logger = Logger('GameStart');

/// When a game started, for the age of correspondence games: lichess's list of ongoing games
/// doesn't say, so it's asked once per game (from the game export) and kept on the phone.
///
/// Null when it can't be known (offline, and never asked before).
final gameStartProvider = FutureProvider.autoDispose.family<DateTime?, GameId>((
  Ref ref,
  GameId id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query('game_start', where: 'gameId = ?', whereArgs: [id.value]);
  if (rows.isNotEmpty) {
    return DateTime.fromMillisecondsSinceEpoch(rows.first['startedAt']! as int);
  }
  try {
    final startedAt = await ref
        .read(lichessClientProvider)
        .readJson(
          Uri(
            path: '/game/export/$id',
            queryParameters: {'moves': 'false', 'tags': 'false', 'clocks': 'false'},
          ),
          headers: {'Accept': 'application/json'},
          mapper: (json) => DateTime.fromMillisecondsSinceEpoch(json['createdAt']! as int),
        );
    await db.insert('game_start', {
      'gameId': id.value,
      'startedAt': startedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return startedAt;
  } catch (e) {
    _logger.fine('Could not get the start of game $id: $e');
    return null;
  }
}, name: 'GameStartProvider');

/// The day of a game started at [start], on [now]: the day it started is day 1.
int correspondenceDay(DateTime start, DateTime now) {
  final startDay = DateTime(start.year, start.month, start.day);
  final today = DateTime(now.year, now.month, now.day);
  // Rounded: a day can be 23 or 25 hours long when the clocks change.
  return (today.difference(startDay).inHours / 24).round() + 1;
}

/// How long a game from [start] to [end] lasted, in words: "lasted 41 days", "lasted 1 day" (a
/// game shorter than a day too).
String gameLasted(DateTime start, DateTime end) {
  final days = end.difference(start).inDays;
  return days <= 1 ? 'lasted 1 day' : 'lasted $days days';
}
