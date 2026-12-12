import 'dart:async';

import 'package:clock/clock.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/move_time.dart';
import 'package:material_ui/material_ui.dart';

/// In a correspondence game, the time the user is spending on their move: it counts while the game
/// is open on their turn (not while the app is in the background), adds up over their visits to
/// the same move, and stops when they play it, then says how long it took.
class const MoveTimeClock({
  required final GameId gameId,

  /// The number of moves played: the user's move is the next one.
  required final int ply,
  required final bool isMyTurn,
  super.key,
}) extends StatefulWidget {
  @override
  State<MoveTimeClock> createState() => _MoveTimeClockState();
}

class _MoveTimeClockState() extends State<MoveTimeClock> {
  /// The time counted on the move before [_since].
  Duration _counted = Duration.zero;

  /// Since when it counts; null when it doesn't (not the user's turn, or in the background).
  DateTime? _since;
  Duration? _lastMove;
  Timer? _ticker;
  late final AppLifecycleListener _lifecycle;

  Duration get _elapsed =>
      _counted + (_since != null ? clock.now().difference(_since!) : Duration.zero);

  @override
  void initState() {
    super.initState();
    _lastMove = readLastMoveTime(widget.gameId);
    if (widget.isMyTurn) _start();
    _lifecycle = AppLifecycleListener(onPause: _pause, onResume: _resume);
  }

  @override
  void didUpdateWidget(MoveTimeClock old) {
    super.didUpdateWidget(old);
    if (old.isMyTurn && !widget.isMyTurn) {
      // The move is played: how long it took.
      final spent = _elapsed;
      _stop();
      _lastMove = spent;
      unawaited(saveLastMoveTime(widget.gameId, spent));
    } else if (!old.isMyTurn && widget.isMyTurn) {
      _start();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _save();
    _ticker?.cancel();
    super.dispose();
  }

  void _start() {
    _counted = readMoveTime(widget.gameId, widget.ply);
    _since = clock.now();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
      // Kept as it goes: the app can be closed at any moment.
      if (_elapsed.inSeconds % 10 == 0) _save();
    });
  }

  void _stop() {
    _ticker?.cancel();
    _ticker = null;
    _since = null;
    _counted = Duration.zero;
  }

  void _pause() {
    if (_since == null) return;
    _counted = _elapsed;
    _since = null;
    _save();
  }

  void _resume() {
    if (widget.isMyTurn && _ticker != null && _since == null) _since = clock.now();
  }

  void _save() {
    if (widget.isMyTurn && _ticker != null) {
      unawaited(saveMoveTime(widget.gameId, widget.ply, _elapsed));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final style = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    if (widget.isMyTurn) {
      return Row(
        key: const ValueKey('move-time-clock'),
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Icon(Icons.timer_outlined, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4.0),
          Text(
            'Thinking ${formatMoveTime(_elapsed)}',
            style: style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      );
    }
    if (_lastMove case final last?) {
      return Align(
        alignment: Alignment.centerRight,
        child: Text('Your last move took ${formatMoveTime(last)}', style: style),
      );
    }
    return const SizedBox.shrink();
  }
}
