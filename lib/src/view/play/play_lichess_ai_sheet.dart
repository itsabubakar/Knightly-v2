import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/ongoing_games_notifier.dart';
import 'package:lichess_mobile/src/model/board_api/board_api.dart';
import 'package:lichess_mobile/src/model/board_api/board_events.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/game/game_screen.dart';
import 'package:lichess_mobile/src/view/game/game_screen_providers.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:material_ui/material_ui.dart';

/// The time controls offered against the lichess AI: the Board API allows Blitz against it.
const kLichessAiClocks = [
  (minutes: 5, increment: 3),
  (minutes: 10, increment: 0),
  (minutes: 10, increment: 5),
  (minutes: 15, increment: 10),
  (minutes: 30, increment: 0),
  (minutes: 30, increment: 20),
];

/// The full id (which the game screen needs) of the game [id] that was just created: it comes with
/// the game start event of [events], or else from the ongoing games. Null when not found.
Future<GameFullId?> startedGameFullId(WidgetRef ref, BoardEvents events, GameId id) => events
    .gameStarted(id, timeout: const Duration(seconds: 8))
    .then<GameFullId?>((started) => started.fullId)
    .catchError((Object _) async {
      ref.invalidate(ongoingGamesProvider);
      final ongoing = await ref.read(ongoingGamesProvider.future);
      return ongoing.firstWhereOrNull((game) => game.id == id)?.fullId;
    });

/// Starts a game against the lichess AI (Stockfish on lichess's servers), played live in Knightly:
/// in a sheet (the form under a title).
class const PlayLichessAiSheet({required final NavigatorState navigator, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return SafeArea(
      child: Padding(
        padding: Styles.bodyPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Play the lichess AI', style: Styles.title),
            const SizedBox(height: 4.0),
            Text(
              'Stockfish on lichess, played live in Knightly. Casual, it counts for your streak and '
              'XP.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16.0),
            PlayLichessAiForm(navigator: navigator, inSheet: true),
          ],
        ),
      ),
    );
  }
}

/// The choices of a game against the lichess AI (Minimal Mono): the level 1 to 8 as a segmented
/// control, the time control (Blitz allowed), the side, and "Play level N". On the Play tab, and in
/// [PlayLichessAiSheet].
class const PlayLichessAiForm({
  required final NavigatorState navigator,

  /// Whether the form is in a sheet, closed once the game starts.
  final bool inSheet = false,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<PlayLichessAiForm> createState() => _PlayLichessAiFormState();
}

class _PlayLichessAiFormState() extends ConsumerState<PlayLichessAiForm> {
  int _level = 3;
  var _clock = kLichessAiClocks[2];

  /// The side of the user, random when null.
  Side? _color;
  bool _starting = false;

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      final events = ref.read(boardEventsProvider);
      final id = await ref
          .read(boardApiRepositoryProvider)
          .challengeAi(
            level: _level,
            clock: (
              time: Duration(minutes: _clock.minutes),
              increment: Duration(seconds: _clock.increment),
            ),
            color: _color,
          );
      final fullId = await startedGameFullId(ref, events, id);
      if (!mounted) return;
      if (fullId == null) throw StateError('The game $id was not found.');
      if (widget.inSheet) Navigator.of(context).pop();
      setState(() => _starting = false);
      await widget.navigator.pushHidingTabBar(
        GameScreen.buildRoute(source: ExistingGameSource(fullId)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      final message = e is ServerException && e.jsonError?['error'] != null
          ? 'Could not start the game: ${e.jsonError!['error']}'
          : 'Could not start the game.';
      showSnackBar(context, message, type: SnackBarType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final label = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Level', style: label),
        const SizedBox(height: 6.0),
        SegmentedButton<int>(
          key: const ValueKey('ai-level'),
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(EdgeInsets.zero),
          ),
          segments: [
            for (var level = 1; level <= 8; level++)
              ButtonSegment(value: level, label: Text('$level')),
          ],
          selected: {_level},
          onSelectionChanged: (selection) => setState(() => _level = selection.first),
        ),
        const SizedBox(height: 14.0),
        Text('Time control', style: label),
        const SizedBox(height: 6.0),
        Wrap(
          spacing: 6.0,
          runSpacing: 6.0,
          children: [
            for (final clock in kLichessAiClocks)
              ChoiceChip(
                label: Text(
                  '${clock.minutes}+${clock.increment}'
                  '${clock.minutes < 8 ? ' Blitz' : ''}',
                ),
                selected: _clock == clock,
                onSelected: (_) => setState(() => _clock = clock),
              ),
          ],
        ),
        const SizedBox(height: 14.0),
        Text('Side', style: label),
        const SizedBox(height: 6.0),
        SegmentedButton<Side?>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: Side.white, label: Text('White')),
            ButtonSegment(value: null, label: Text('Random')),
            ButtonSegment(value: Side.black, label: Text('Black')),
          ],
          selected: {_color},
          onSelectionChanged: (selection) => setState(() => _color = selection.first),
        ),
        const SizedBox(height: 16.0),
        FilledButton.icon(
          key: const ValueKey('play-ai'),
          icon: _starting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow),
          label: Text('Play level $_level'),
          onPressed: _starting ? null : _start,
        ),
      ],
    );
  }
}
