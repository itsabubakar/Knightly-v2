import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/common/id.dart';

/// The time the user spent on their move in a correspondence game, over all their visits to it:
/// kept on this device, per game.
String _moveKey(GameId id) => 'knightly.moveTime.${id.value}';
String _lastMoveKey(GameId id) => 'knightly.lastMoveTime.${id.value}';

/// The time spent so far on the user's move at [ply] (the number of moves before it) of the game
/// [id]; zero for a move not looked at yet.
Duration readMoveTime(GameId id, int ply) {
  final value = LichessBinding.instance.sharedPreferences.getString(_moveKey(id));
  final parts = value?.split('|');
  if (parts == null || parts.length != 2 || int.tryParse(parts[0]) != ply) return Duration.zero;
  return Duration(seconds: int.tryParse(parts[1]) ?? 0);
}

/// Keeps [spent] as the time spent on the user's move at [ply] of the game [id].
Future<void> saveMoveTime(GameId id, int ply, Duration spent) =>
    LichessBinding.instance.sharedPreferences.setString(_moveKey(id), '$ply|${spent.inSeconds}');

/// The time the user's last move in the game [id] took, once played; null before.
Duration? readLastMoveTime(GameId id) {
  final seconds = LichessBinding.instance.sharedPreferences.getInt(_lastMoveKey(id));
  return seconds == null ? null : Duration(seconds: seconds);
}

/// The user played their move in the game [id], after [spent] on it.
Future<void> saveLastMoveTime(GameId id, Duration spent) async {
  final prefs = LichessBinding.instance.sharedPreferences;
  await prefs.setInt(_lastMoveKey(id), spent.inSeconds);
  await prefs.remove(_moveKey(id));
}

/// [duration] as a clock: "7:40", "1:02:05".
String formatMoveTime(Duration duration) {
  final h = duration.inHours;
  final m = duration.inMinutes.remainder(60);
  final s = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
