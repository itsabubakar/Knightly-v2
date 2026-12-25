import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/review/review_progress.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:material_ui/material_ui.dart';

/// The user's own finished game shown in [state], whose best move arrow stays locked until they
/// have been through it; null for any other board (no lock).
GameId? ownReviewedGameId(AnalysisState state, AuthUser? authUser) {
  final game = state.archivedGame;
  if (game == null || authUser == null || game.source.isImport) return null;
  return game.playerSideOf(authUser.user.id) != null ? game.id : null;
}

/// Whether the engine is hidden on [state]'s board: the user's own game, not reviewed to the last
/// move yet, with "Hide the engine until I've reviewed" on (the default). It hides the eval bar,
/// the engine lines, the evaluations and the engine's move in the computer's comments, but not
/// the mistake glyphs: the user sees where they went wrong and looks for what to play.
///
/// Hidden while the progress is loading too.
bool engineHiddenForReview(WidgetRef ref, AnalysisState state) {
  if (!ref.watch(analysisPreferencesProvider.select((p) => p.hideEngineUntilReviewed))) {
    return false;
  }
  final gameId = ownReviewedGameId(state, ref.watch(authControllerProvider));
  if (gameId == null) return false;
  return !(ref.watch(reviewProgressProvider(gameId)).value?.unlocked ?? false);
}

/// Whether the best move arrow is locked on [state]'s board: the user's own game, not reviewed to
/// the last move yet, with "Lock it in my games until I've reviewed" on (the default).
///
/// Locked while the progress is loading too.
bool bestMoveArrowLockedForReview(WidgetRef ref, AnalysisState state) {
  if (!ref.watch(boardPreferencesProvider.select((p) => p.lockBestMoveArrowUntilReviewed))) {
    return false;
  }
  final gameId = ownReviewedGameId(state, ref.watch(authControllerProvider));
  if (gameId == null) return false;
  return !(ref.watch(reviewProgressProvider(gameId)).value?.unlocked ?? false);
}

/// The last ply of the main line of [state]'s game.
int mainlineLastPly(AnalysisState state) =>
    state.root.mainline.lastOrNull?.position.ply ?? state.root.position.ply;

/// "Move 10 of 31": the moves (not plies) of the game.
String reviewMoveText(int ply, int lastPly) => 'Move ${(ply + 1) ~/ 2} of ${(lastPly + 1) ~/ 2}';

/// The locked best move arrow: a grey arrow in a ring that fills as the user goes through the game.
class const ReviewRingIcon({required final double progress, super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return SizedBox.square(
      dimension: 26.0,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 2.0,
              strokeCap: StrokeCap.round,
              color: scheme.primary,
              backgroundColor: scheme.outlineVariant,
            ),
          ),
          Icon(Icons.arrow_outward, size: 15.0, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// The popup of the locked best move arrow: how far the user is, Continue review or Show anyway.
///
/// Returns whether the user chose to show the arrow anyway.
Future<bool> showReviewLockDialog(
  BuildContext context, {
  required int furthestPly,
  required int lastPly,
}) async {
  final progress = lastPly <= 0 ? 1.0 : (furthestPly / lastPly).clamp(0.0, 1.0);
  final showAnyway = await showAdaptiveDialog<bool>(
    context: context,
    builder: (context) {
      final scheme = ColorScheme.of(context);
      return AlertDialog.adaptive(
        title: const Text('Finish your review first'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Go through your game to the last move and decide what you would have played. The '
              'best move arrow and the engine unlock when you reach the end.',
            ),
            const SizedBox(height: 16.0),
            LinearProgressIndicator(
              value: progress,
              minHeight: 4.0,
              color: scheme.primary,
              backgroundColor: scheme.outlineVariant,
            ),
            const SizedBox(height: 6.0),
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 12.0, color: scheme.onSurfaceVariant),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(reviewMoveText(furthestPly, lastPly)),
                  Text('${(progress * 100).round()} %'),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Show anyway'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Continue review'),
          ),
        ],
      );
    },
  );
  return showAnyway ?? false;
}
