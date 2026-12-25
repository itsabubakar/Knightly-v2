import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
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
    // Knightly: each tagged move's tags, shown after it, with Knightly's reasons once the engine
    // shows (a reason can name the move that refutes it).
    final review = reviewGameId != null ? ref.watch(gameReviewProvider(reviewGameId)).value : null;
    final nameTactic = ref.watch(autoTagSettingsProvider.select((s) => s.nameTactic));
    // Read again when a tag is renamed.
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final tagNotes = review == null
        ? null
        : {
            for (final ply in review.tags.map((tag) => tag.ply).toSet())
              ply: [
                for (final tagId in review.tagsAt(ply))
                  if (tagList.byId(tagId)?.label ?? tagId case final label)
                    switch (review.autoAt(ply, tagId)) {
                      null => label,
                      (:final theme, :final reason) =>
                        autoTagLabel(label, theme, nameTactic: nameTactic) +
                            (engineHidden || reason.isEmpty ? '' : ': $reason'),
                    },
              ].join(' · '),
          }.lock;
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
              tagNotes: tagNotes,
            ),
            // Knightly: a correspondence game going on, no premove saved yet: how to save one.
            if (analysisState.forecast case final forecast?
                when forecast.lines.isEmpty && analysisState.archivedGame == null)
              Padding(
                key: const ValueKey('premove-hint'),
                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                child: Text(
                  'Premoves: play a line, then press and hold your move.',
                  style: TextStyle(fontSize: 12.5, color: ColorScheme.of(context).onSurfaceVariant),
                ),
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
