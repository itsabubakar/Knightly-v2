import 'dart:async';

import 'package:clock/clock.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/move_time.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The time the user is spending on a puzzle, like the thinking clock of a correspondence game: it
/// counts while the puzzle is being solved (not while the app is in the background), stops when
/// it's over, then says how long it took. It starts again with the next puzzle.
class const PuzzleThinkingClock({
  required final PuzzleId puzzleId,

  /// Whether the puzzle is being solved; false once it's over (solved, failed, or the solution
  /// shown).
  required final bool solving,

  /// How it went, once over: "Solved in", or "Took" when it was missed.
  required final PuzzleResult? result,
  super.key,
}) extends StatefulWidget {
  @override
  State<PuzzleThinkingClock> createState() => _PuzzleThinkingClockState();
}

class _PuzzleThinkingClockState() extends State<PuzzleThinkingClock> {
  /// The time counted before [_since].
  Duration _counted = Duration.zero;

  /// Since when it counts; null when it doesn't (over, or in the background).
  DateTime? _since;

  /// Whether it ran for this puzzle: nothing is shown before (loading, or a puzzle only viewed).
  bool _ran = false;
  Timer? _ticker;
  late final AppLifecycleListener _lifecycle;

  Duration get _elapsed =>
      _counted + (_since != null ? clock.now().difference(_since!) : Duration.zero);

  @override
  void initState() {
    super.initState();
    if (widget.solving) _start();
    _lifecycle = AppLifecycleListener(onPause: _pause, onResume: _resume);
  }

  @override
  void didUpdateWidget(PuzzleThinkingClock old) {
    super.didUpdateWidget(old);
    if (old.puzzleId != widget.puzzleId) {
      // The next puzzle: from zero.
      _ticker?.cancel();
      _ticker = null;
      _since = null;
      _counted = Duration.zero;
      _ran = false;
      if (widget.solving) _start();
    } else if (old.solving && !widget.solving) {
      // Over: the time stays.
      _counted = _elapsed;
      _since = null;
      _ticker?.cancel();
      _ticker = null;
    } else if (!old.solving && widget.solving) {
      _start();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker?.cancel();
    super.dispose();
  }

  void _start() {
    _ran = true;
    _since = clock.now();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _pause() {
    if (_since == null) return;
    _counted = _elapsed;
    _since = null;
  }

  void _resume() {
    if (widget.solving && _ticker != null && _since == null) _since = clock.now();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ran) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    final style = TextStyle(
      fontSize: 12.5,
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final time = formatMoveTime(_elapsed);
    return Row(
      key: const ValueKey('puzzle-thinking-clock'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.solving) ...[
          Icon(Icons.timer_outlined, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4.0),
        ],
        Text(
          widget.solving
              ? 'Thinking $time'
              : widget.result == PuzzleResult.win
              ? 'Solved in $time'
              : 'Took $time',
          style: style,
        ),
      ],
    );
  }
}
