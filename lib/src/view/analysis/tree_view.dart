import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/view/analysis/review_lock.dart';
import 'package:lichess_mobile/src/view/game/game_result_dialog.dart';
import 'package:lichess_mobile/src/widgets/pgn.dart';
import 'package:lichess_mobile/src/widgets/variations_bar.dart';
import 'package:material_ui/material_ui.dart';

class const AnalysisTreeView(final AnalysisOptions options) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctrlProvider = analysisControllerProvider(options);

    final analysisState = ref.watch(ctrlProvider).requireValue;
    final prefs = ref.watch(analysisPreferencesProvider);
    // enable computer analysis takes effect here only if it's a lichess game
    final enableServerAnalysis = !options.isLichessGameAnalysis || prefs.enableServerAnalysis;
    final currentNode =
        analysisState.root.branchesOn(analysisState.currentPath).lastOrNull ?? analysisState.root;
    // Knightly: the moves the user tagged in their own game.
    final reviewGameId = ownReviewedGameId(analysisState, ref.watch(authControllerProvider));
    // Knightly: no evaluations, engine lines nor "Bg3 was best" in the user's own game until they
    // have reviewed it; the mistake glyphs stay.
    final engineHidden = engineHiddenForReview(ref, analysisState);
    final taggedPlies = reviewGameId != null
        ? ref.watch(gameReviewProvider(reviewGameId)).value?.tags.map((tag) => tag.ply).toISet()
        : null;
    return MovesWithVariationsBar(
      currentNode: currentNode,
      currentPath: analysisState.currentPath,
      showAnnotations: enableServerAnalysis && prefs.showAnnotations,
      onJump: (path) => ref.read(ctrlProvider.notifier).userJump(path),
      movesBuilder: (context, bottomPadding) => SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: Column(
          children: [
            DebouncedPgnTreeView(
              root: analysisState.root,
              currentPath: analysisState.currentPath,
              livePath: analysisState.pathToLiveMove,
              pgnRootComments: analysisState.pgnRootComments,
              notifier: ref.read(ctrlProvider.notifier),
              // Avoid overlap with the divider of the analysis tab bar
              showTopDivider: false,
              shouldShowComputerAnalysis: enableServerAnalysis,
              hideEngine: engineHidden,
              shouldShowComments: enableServerAnalysis && prefs.showPgnComments,
              // Knightly: the user's comments are apart from the computer's, with their own switch.
              shouldShowUserComments: ref.read(ctrlProvider.notifier).canCommentMoves
                  ? prefs.showUserComments
                  : null,
              shouldShowAnnotations: enableServerAnalysis && prefs.showAnnotations,
              premovePaths: analysisState.forecast?.lines,
              displayMode: prefs.inlineNotation ? .inlineNotation : .twoColumn,
              taggedPlies: taggedPlies,
            ),
            if (analysisState.archivedGame != null)
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: GameResult(game: analysisState.archivedGame!),
              ),
          ],
        ),
      ),
    );
  }
}
