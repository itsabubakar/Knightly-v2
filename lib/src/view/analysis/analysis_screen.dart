import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_report.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_source.dart';
import 'package:lichess_mobile/src/model/analysis/best_move_arrow.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_preferences.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/game/player.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/review_progress.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/focus_detector.dart';
import 'package:lichess_mobile/src/utils/immersive_mode.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/utils/share.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_actions.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_layout.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_player_widget.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_settings_screen.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_share_screen.dart';
import 'package:lichess_mobile/src/view/analysis/board_size_toggle_button.dart';
import 'package:lichess_mobile/src/view/analysis/conditional_premoves.dart';
import 'package:lichess_mobile/src/view/analysis/game_analysis_board.dart';
import 'package:lichess_mobile/src/view/analysis/retro_screen.dart';
import 'package:lichess_mobile/src/view/analysis/review_lock.dart';
import 'package:lichess_mobile/src/view/analysis/server_analysis.dart';
import 'package:lichess_mobile/src/view/analysis/tree_view.dart';
import 'package:lichess_mobile/src/view/engine/engine_gauge.dart';
import 'package:lichess_mobile/src/view/engine/engine_lines.dart';
import 'package:lichess_mobile/src/view/explorer/explorer_view.dart';
import 'package:lichess_mobile/src/view/game/exported_game_title.dart';
import 'package:lichess_mobile/src/view/game/game_common_widgets.dart';
import 'package:lichess_mobile/src/view/review/tag_move_sheet.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/view/study/add_pgn_to_study_screen.dart';
import 'package:lichess_mobile/src/view/study_tracker/session_clock.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/view/training/puzzle_analysis.dart';
import 'package:lichess_mobile/src/view/user/user_or_profile_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_action_sheet.dart';
import 'package:lichess_mobile/src/widgets/adaptive_choice_picker.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/move_times_chart.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_context_menu_button.dart';
import 'package:lichess_mobile/src/widgets/user.dart';
import 'package:lichess_mobile/src/widgets/variant_app_bar_title.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

final _logger = Logger('AnalysisScreen');

/// The fields of [AnalysisState] shown by [_AnalysisScreen] and its app bar.
typedef _AnalysisScreenData = ({
  ExportedGame? archivedGame,
  Variant variant,
  Side pov,
  bool isComputerAnalysisAllowed,
  bool hasChartClocks,
});

class const AnalysisScreen({
  required final AnalysisOptions options,

  /// Knightly: the moves to tag or a pattern's cases, gone through on the board.
  final TagQueue? queue,

  /// Knightly: opened from a puzzle of a review: a strip says which ("Puzzle 3 of 12"), yellow for
  /// a retry, with Back to review.
  final ({String label, bool retry})? fromReview,

  /// Knightly: a position to make a puzzle of (a shared problem): its solution hidden in the
  /// moves, and a strip to save it.
  final PuzzleToAnalyse? puzzle,
  super.key,
}) extends StatelessWidget {
  static Route<dynamic> buildRoute(
    AnalysisOptions options, {
    TagQueue? queue,
    ({String label, bool retry})? fromReview,
    PuzzleToAnalyse? puzzle,
  }) {
    return buildScreenRoute(
      screen: AnalysisScreen(
        options: options,
        queue: queue,
        fromReview: fromReview,
        puzzle: puzzle,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _AnalysisScreen(options: options, queue: queue, fromReview: fromReview, puzzle: puzzle);
  }
}

class const _AnalysisScreen({
  required final AnalysisOptions options,
  final TagQueue? queue,
  final ({String label, bool retry})? fromReview,
  final PuzzleToAnalyse? puzzle,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<_AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState() extends ConsumerState<_AnalysisScreen> {
  @override
  void initState() {
    super.initState();
    // Knightly: how far the user goes through their own game (the best move arrow unlocks at the
    // last move). The position the board opens on doesn't count, only where the user goes.
    ref.listenManual<UciPath?>(
      analysisControllerProvider(widget.options).select((s) => s.value?.currentPath),
      (previous, next) {
        if (previous != null && next != null) unawaited(_onReviewMove());
      },
    );
  }

  Future<void> _onReviewMove() async {
    final state = ref.read(analysisControllerProvider(widget.options)).value;
    if (state == null || !state.isOnMainline) return;
    final gameId = ownReviewedGameId(state, ref.read(authControllerProvider));
    if (gameId == null) return;
    final snackBar = SnackBarPresenter.of(context);
    final unlocked = await ref
        .read(reviewProgressProvider(gameId).notifier)
        .reached(state.currentPosition.ply, mainlineLastPly(state));
    if (unlocked && snackBar.mounted) {
      snackBar.show('Review done. The best move arrow and the engine are unlocked.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrlProvider = analysisControllerProvider(widget.options);
    // Only the fields shown by the screen and its app bar: the screen is not rebuilt on every move,
    // which would also redraw the pinned bar buttons on iOS 26.
    final asyncState = ref.watch(
      ctrlProvider.select(
        (s) => switch (s) {
          AsyncData(value: final state) => AsyncData<_AnalysisScreenData>((
            archivedGame: state.archivedGame,
            variant: state.variant,
            pov: state.pov,
            isComputerAnalysisAllowed: state.isComputerAnalysisAllowed,
            hasChartClocks: state.chartClocks.isNotEmpty,
          )),
          AsyncError(:final error, :final stackTrace) => AsyncError<_AnalysisScreenData>(
            error,
            stackTrace,
          ),
          _ => const AsyncLoading<_AnalysisScreenData>(),
        },
      ),
    );

    final value = asyncState.value;
    if (asyncState case AsyncError(:final error, :final stackTrace)) {
      _logger.severe('Cannot load analysis:', error, stackTrace);
    }
    final shareActions = value != null
        ? _shareMenuActions(
            archivedGame: value.archivedGame,
            pov: value.pov,
            isComputerAnalysisAllowed: value.isComputerAnalysisAllowed,
          )
        : const <ContextMenuAction>[];

    // The same tree in every state, so that the scaffold and its app bar are updated, not replaced,
    // once the analysis is loaded.
    return WakelockWidget(
      child: PlatformScaffold(
        extendBodyBehindAppBar: false,
        resizeToAvoidBottomInset: false,
        appBar: PlatformAppBar(
          compactButtons: true,
          title: switch (value?.archivedGame) {
            final archivedGame? => ExportedGameTitle(
              meta: archivedGame.meta,
              lastMoveAt: archivedGame.data.lastMoveAt,
              isImport: archivedGame.source.isImport,
              importDate: archivedGame.data.importDate,
              isTournament: archivedGame.data.arenaTournamentId != null,
            ),
            null when value != null => VariantAppBarTitle(
              variant: value.variant,
              title: context.l10n.analysis,
            ),
            null => const ExportedGameTitleLoading(),
          },
          actions: [
            // Nothing to bookmark or share (a correspondence game going on): no empty menu.
            if (value != null && (value.archivedGame != null || shareActions.isNotEmpty))
              ContextMenuIconButton(
                icon: const Icon(Icons.more_horiz),
                semanticsLabel: context.l10n.menu,
                actions: [
                  if (value.archivedGame case final archivedGame?)
                    ContextMenuAction(
                      icon: archivedGame.data.bookmarked == true
                          ? Icons.bookmark_remove_outlined
                          : Icons.bookmark_add_outlined,
                      label: archivedGame.data.bookmarked == true
                          ? context.l10n.mobileRemoveBookmark
                          : context.l10n.bookmarkThisGame,
                      onPressed: () => ref.read(ctrlProvider.notifier).toggleBookmark(),
                    ),
                  if (shareActions.isNotEmpty)
                    ContextMenuAction(
                      icon: Theme.of(context).platform == TargetPlatform.iOS
                          ? Icons.ios_share_outlined
                          : Icons.share_outlined,
                      label: context.l10n.mobileShare,
                      onPressed: null,
                      submenu: shareActions,
                    ),
                ],
              ),
          ],
        ),
        body: switch (asyncState) {
          AsyncData(:final value) => switch (widget.queue) {
            final queue? => TagQueueHost(
              queue: queue,
              options: widget.options,
              child: _TabbedBody(options: widget.options, showMoveTimes: value.hasChartClocks),
            ),
            null when widget.puzzle != null => PuzzleAnalysisHost(
              puzzle: widget.puzzle!,
              options: widget.options,
              child: _TabbedBody(options: widget.options, showMoveTimes: value.hasChartClocks),
            ),
            null when widget.fromReview != null => Column(
              children: [
                Container(
                  key: const ValueKey('analysis-from-review'),
                  padding: const EdgeInsets.fromLTRB(16.0, 4.0, 4.0, 4.0),
                  color:
                      (widget.fromReview!.retry
                              ? retryColor(context)
                              : ColorScheme.of(context).primary)
                          .withValues(alpha: 0.16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.fromReview!.label} · from your review',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.0, fontWeight: FontWeight.w600),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('analysis-back-to-review'),
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Back to review'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _TabbedBody(options: widget.options, showMoveTimes: value.hasChartClocks),
                ),
              ],
            ),
            // Move times can only be shown for games played with a clock.
            null => _TabbedBody(options: widget.options, showMoveTimes: value.hasChartClocks),
          },
          AsyncError() => FullScreenRetryRequest(onRetry: () => ref.invalidate(ctrlProvider)),
          _ => const Center(child: CircularProgressIndicator.adaptive()),
        },
      ),
    );
  }

  List<ContextMenuAction> _shareMenuActions({
    required ExportedGame? archivedGame,
    required Side pov,
    required bool isComputerAnalysisAllowed,
  }) {
    return [
      // Share the original game from the server: URL, GIF and PGN downloads.
      if (archivedGame != null)
        ...makeFinishedGameShareMenuActions(
          context,
          ref,
          gameId: archivedGame.id,
          orientation: pov,
          finished: archivedGame.finished,
        ),
      // share position as FEN can be used to quickly analyze a position, so engine must be allowed to access
      if (isComputerAnalysisAllowed)
        ContextMenuAction(
          label: context.l10n.mobileSharePositionAsFEN,
          onPressed: () {
            final currentState = ref.read(analysisControllerProvider(widget.options)).requireValue;
            launchShareDialog(context, ShareParams(text: currentState.currentPosition.fen));
          },
        ),
      // Shares the current PGN, including local analysis and edited tags. Can be
      // used to quickly analyze a position, so the engine must be allowed to access.
      if (isComputerAnalysisAllowed)
        ContextMenuAction(
          label: context.l10n.mobileShareLocalAnalysisPgn,
          onPressed: () {
            Navigator.of(context).push(AnalysisShareScreen.buildRoute(options: widget.options));
          },
        ),
    ];
  }
}

/// Owns the tab list and its controller.
///
/// Which tabs are available depends on the loaded game, so the list can only be built once the
/// analysis state is available.
class const _TabbedBody({required final AnalysisOptions options, required final bool showMoveTimes})
    extends StatefulWidget {
  @override
  State<_TabbedBody> createState() => _TabbedBodyState();
}

class _TabbedBodyState() extends State<_TabbedBody> with SingleTickerProviderStateMixin {
  late final List<AnalysisTab> tabs;
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();

    tabs = [
      AnalysisTab.explorer,
      AnalysisTab.moves,
      if (widget.options case ArchivedGame()) AnalysisTab.summary,
      if (widget.showMoveTimes) AnalysisTab.moveTimes,
      if (widget.options case ActiveCorrespondenceGame()) AnalysisTab.conditionalPremoves,
    ];

    _tabController = TabController(
      vsync: this,
      initialIndex: tabs.indexOf(AnalysisTab.moves),
      length: tabs.length,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _Body(
      options: widget.options,
      controller: _tabController,
      tabs: tabs,
      smallBoard: isSmallBoardByDefault(context),
    );
  }
}

class const _Body({
  required final AnalysisOptions options,
  required final TabController controller,
  required final List<AnalysisTab> tabs,
  required final bool smallBoard,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analysisPrefs = ref.watch(analysisPreferencesProvider);
    final enginePrefs = ref.watch(engineEvaluationPreferencesProvider);
    final numEvalLines = enginePrefs.numEvalLines;

    final ctrlProvider = analysisControllerProvider(options);
    final analysisState = ref.watch(ctrlProvider).requireValue;
    // Knightly: no eval bar nor engine lines in the user's own game until they have reviewed it.
    final engineHidden = engineHiddenForReview(ref, analysisState);
    final showEvaluationGauge = analysisPrefs.showEvaluationGauge && !engineHidden;
    // Knightly's analysis and lichess's: which the game has, and which is shown.
    final gameId = analysisState.gameId;
    final lichessHasAnalysis = analysisState.archivedGame?.white.analysis != null;
    final hasLocalAnalysis =
        gameId != null &&
        ((ref.watch(hasLocalAnalysisProvider(gameId)).value ?? false) ||
            (analysisState.serverAnalysisSource != null &&
                ref.watch(localAnalysisIsDeepProvider(analysisState.serverAnalysisSource!)) !=
                    null));
    final hasBothAnalyses = lichessHasAnalysis && hasLocalAnalysis;
    final shownSource = !hasBothAnalyses
        ? null
        : ref.watch(analysisSourceChoiceProvider(gameId)) ?? AnalysisSource.knightly;

    final isEngineAvailable = analysisState.isEngineAvailable(enginePrefs);
    final currentNode = analysisState.currentNode;
    final pov = analysisState.pov;

    Widget? boardFooter;
    Widget? boardHeader;
    if (analysisState.archivedGame != null) {
      final hasClock =
          analysisState.isOnMainline &&
          analysisState.currentPosition.ply < analysisState.archivedGame!.steps.length;
      final footerPlayer = analysisState.archivedGame!.playerOf(pov);
      final headerPlayer = analysisState.archivedGame!.playerOf(pov.opposite);
      final footerClock = hasClock
          ? analysisState.archivedGame!.archivedClockOf(pov, analysisState.currentPosition.ply)
          : null;
      final headerClock = hasClock
          ? analysisState.archivedGame!.archivedClockOf(
              pov.opposite,
              analysisState.currentPosition.ply,
            )
          : null;
      final resultString = analysisState.pgnHeaders.get('Result');
      final result = resultString != null
          ? AnalysisGameResult.resultFromPgnResult(resultString)
          : null;
      boardFooter = AnalysisPlayerWidget(
        playerNameWidget: _PlayerName(player: footerPlayer),
        clock: footerClock,
        isSideToMove: analysisState.currentPosition.turn == pov,
        result: result,
        side: pov,
      );
      boardHeader = AnalysisPlayerWidget(
        playerNameWidget: _PlayerName(player: headerPlayer),
        clock: headerClock,
        isSideToMove: analysisState.currentPosition.turn == pov.opposite,
        result: result,
        side: pov.opposite,
      );
    } else if (options case Pgn()) {
      final playerWidgets = playerWidgetsFromPgnHeaders(
        pgnHeaders: analysisState.pgnHeaders,
        sideToMove: analysisState.currentPosition.turn,
        whiteClock: analysisState.currentPosition.turn == Side.white
            ? analysisState.clocks?.parentClock
            : analysisState.clocks?.clock,
        blackClock: analysisState.currentPosition.turn == Side.black
            ? analysisState.clocks?.parentClock
            : analysisState.clocks?.clock,
      );

      (boardFooter, boardHeader) = pov == Side.white
          ? (playerWidgets.white, playerWidgets.black)
          : (playerWidgets.black, playerWidgets.white);
    }

    return FocusDetector(
      onFocusRegained: () {
        if (context.mounted) {
          ref.read(analysisControllerProvider(options).notifier).onFocusRegained();
        }
      },
      child: AnalysisLayout(
        tabs: tabs,
        tabController: controller,
        pov: pov,
        sideToMove: analysisState.currentPosition.turn,
        boardBuilder: (context, boardSize, borderRadius) =>
            GameAnalysisBoard(options: options, boardSize: boardSize, boardRadius: borderRadius),
        smallBoard: smallBoard,
        boardHeader: boardHeader,
        // Knightly: the time on the analysis board, counted while it's open (not while trying moves
        // in a correspondence game going on).
        boardFooter: switch (options) {
          Pgn(countsAnalysisTime: false) || ActiveCorrespondenceGame() => boardFooter,
          _ => BoardFooterWithClock(
            footer: boardFooter,
            clock: const SessionClock(category: Discipline.analysis),
          ),
        },
        engineGaugeBuilder: showEvaluationGauge && analysisState.hasAvailableEval(enginePrefs)
            ? (context) {
                return EngineGauge(params: analysisState.engineGaugeParams(enginePrefs));
              }
            : null,
        engineLines:
            isEngineAvailable && numEvalLines > 0 && analysisPrefs.showEngineLines && !engineHidden
            ? EngineLines(
                filters: (
                  context: analysisState.evaluationContext,
                  path: analysisState.currentPath,
                ),
                onTapMove: ref.read(ctrlProvider.notifier).onUserMove,
                analysisState: analysisState,
              )
            : null,
        bottomBar: _BottomBar(options: options, tabController: controller),
        bottomBarOverContent: true,
        pockets: analysisState.currentPosition.pockets,
        children: [
          ExplorerView(
            pov: pov,
            isComputerAnalysisAllowed: analysisState.isComputerAnalysisAllowed,
            position: currentNode.position,
            opening: explorerOpening(
              context,
              variant: analysisState.variant,
              isRootNode: analysisState.currentNode.isRoot,
              nodeOpening: analysisState.currentNode.opening,
              branchOpening: analysisState.currentBranchOpening,
            ),
            onMoveSelected: (move) {
              ref.read(ctrlProvider.notifier).onUserMove(move);
            },
          ),
          AnalysisTreeView(options),
          if (options case ArchivedGame())
            ServerAnalysisSummary(
              serverAnalysisSource: analysisState.serverAnalysisSource,
              playersAnalysis: analysisState.playersAnalysis,
              pgnHeaders: analysisState.pgnHeaders,
              whiteUser: analysisState.archivedGame?.white.user,
              blackUser: analysisState.archivedGame?.black.user,
              acplChartParams: analysisState.acplChartData != null
                  ? (
                      acplChartData: analysisState.acplChartData!,
                      division: analysisState.division,
                      rootPly: analysisState.root.position.ply,
                      currentNodePly: analysisState.currentPosition.ply,
                      isOnMainline: analysisState.isOnMainline,
                      onJumpToNode: ref
                          .read(analysisControllerProvider(options).notifier)
                          .jumpToNthNodeOnMainline,
                    )
                  : null,
              onRequestServerAnalysis: ref.read(ctrlProvider.notifier).requestServerAnalysis,
              report: buildAnalysisReport(analysisState.root, division: analysisState.division),
              onJumpToMove: ref.read(ctrlProvider.notifier).jumpToNthNodeOnMainline,
              hideEngine: engineHidden,
              shownSource: shownSource,
              onSwitchSource: hasBothAnalyses
                  ? (source) {
                      final gameId = analysisState.gameId!;
                      ref.read(analysisSourceChoiceProvider(gameId).notifier).choose(source);
                      if (source == AnalysisSource.lichess) {
                        // lichess's analysis again: the game as lichess exports it.
                        ref.invalidate(analysisControllerProvider(options));
                      } else {
                        ref.read(serverAnalysisServiceProvider).restoreLocalAnalysis(gameId);
                      }
                    }
                  : null,
              onAnalyseOnPhone:
                  lichessHasAnalysis &&
                      !hasLocalAnalysis &&
                      analysisState.serverAnalysisSource != null
                  ? () {
                      ref
                          .read(analysisSourceChoiceProvider(analysisState.gameId!).notifier)
                          .choose(AnalysisSource.knightly);
                      ref
                          .read(serverAnalysisServiceProvider)
                          .requestAnalysis(analysisState.serverAnalysisSource!);
                    }
                  : null,
            ),
          if (tabs.contains(AnalysisTab.moveTimes))
            ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
                  child: ListSectionHeader(title: Text(context.l10n.moveTimes)),
                ),
                MoveTimesChart(
                  params: (
                    moveTimes: analysisState.chartMoveTimes,
                    clocks: analysisState.chartClocks,
                    division: analysisState.division,
                    rootPly: analysisState.root.position.ply,
                    currentNodePly: analysisState.currentPosition.ply,
                    isOnMainline: analysisState.isOnMainline,
                    onJumpToNode: ref
                        .read(analysisControllerProvider(options).notifier)
                        .jumpToNthNodeOnMainline,
                  ),
                ),
              ],
            ),
          if (options case ActiveCorrespondenceGame()) ConditionalPremoves(options),
        ],
      ),
    );
  }
}

class const _PlayerName({required final Player player}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return player.user != null
        ? UserFullNameWidget.player(
            user: player.user,
            name: player.name,
            rating: player.rating,
            ratingDiff: player.ratingDiff,
            provisional: player.provisional,
            aiLevel: player.aiLevel,
            style: const TextStyle(fontWeight: FontWeight.bold),
            onTap: () => Navigator.of(context).push(UserOrProfileScreen.buildRoute(player.user!)),
          )
        : Text(player.fullName(context.l10n));
  }
}

class const _BottomBar({
  required final AnalysisOptions options,
  required final TabController tabController,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctrlProvider = analysisControllerProvider(options);
    final analysisState = ref.watch(ctrlProvider).requireValue;
    final showBestMoveArrow = ref.watch(bestMoveArrowProvider);

    // Knightly: the moves of the user's own finished games can be tagged (an archived game is
    // finished: no tagging during a live game).
    final authUser = ref.watch(authControllerProvider);
    final archivedGame = analysisState.archivedGame;
    final mySide = authUser != null ? archivedGame?.playerSideOf(authUser.user.id) : null;
    final san = analysisState.currentNode.sanMove?.san;
    final ply = analysisState.currentPosition.ply;
    // Going through the moves to tag (or a pattern's cases): Tag tags the queue's move, wherever
    // the board is.
    final queueScope = TagQueueScope.maybeOf(context);
    final canTag =
        archivedGame != null &&
        mySide != null &&
        (queueScope != null || analysisState.isOnMainline);
    final review = canTag ? ref.watch(gameReviewProvider(archivedGame.id)).value : null;
    final isTagged = review?.tagsAt(ply).isNotEmpty ?? false;
    // A cobalt dot on the Tag button: the game has game tags.
    final hasVerdict = review?.verdicts.isNotEmpty ?? false;

    // Knightly: the user's own game locks the best move arrow until they have been through it.
    final reviewGameId = ownReviewedGameId(analysisState, authUser);
    final reviewProgress = reviewGameId != null
        ? ref.watch(reviewProgressProvider(reviewGameId)).value
        : null;
    final lastPly = mainlineLastPly(analysisState);
    // Locked while the progress is loading too, unless the user keeps it unlocked.
    final arrowLocked = reviewGameId != null && bestMoveArrowLockedForReview(ref, analysisState);

    return BottomBar(
      cupertinoGlass: true,
      children: [
        BottomBarGroup(
          children: [
            BottomBarButton(
              label: context.l10n.menu,
              onTap: () {
                _showAnalysisMenu(context, ref);
              },
              icon: Icons.menu,
            ),
            if (analysisState.isComputerAnalysisAllowed)
              if (arrowLocked)
                BottomBarButton(
                  key: const ValueKey('locked-best-move-arrow'),
                  label: context.l10n.bestMoveArrow,
                  icon: Icons.arrow_outward,
                  iconWidget: ReviewRingIcon(progress: reviewProgress?.fraction(lastPly) ?? 0.0),
                  onTap: () async {
                    final showAnyway = await showReviewLockDialog(
                      context,
                      furthestPly: reviewProgress?.furthestPly ?? 0,
                      lastPly: lastPly,
                    );
                    if (showAnyway) {
                      await ref.read(reviewProgressProvider(reviewGameId).notifier).unlock();
                      ref.read(bestMoveArrowProvider.notifier).show();
                    }
                  },
                )
              else
                BottomBarButton(
                  key: const ValueKey('toggle-best-move-arrow'),
                  label: context.l10n.bestMoveArrow,
                  icon: Icons.arrow_outward,
                  highlighted: showBestMoveArrow,
                  onTap: () => ref.read(bestMoveArrowProvider.notifier).toggle(),
                ),
            if (canTag)
              BottomBarButton(
                key: const ValueKey('tag-move'),
                label: 'Tag move',
                icon: Icons.sell_outlined,
                iconWidget: hasVerdict
                    ? Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            Icons.sell_outlined,
                            color: isTagged ? ColorScheme.of(context).primary : null,
                          ),
                          Positioned(
                            key: const ValueKey('game-tagged-dot'),
                            top: -2.0,
                            right: -4.0,
                            child: Container(
                              width: 7.0,
                              height: 7.0,
                              decoration: BoxDecoration(
                                color: ColorScheme.of(context).primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      )
                    : null,
                highlighted: isTagged,
                // At the start or the end of the game, the sheet opens on the Game tab.
                onTap: () => queueScope != null
                    ? queueScope.onTag()
                    : showReviewSheet(
                        context,
                        ref,
                        info: reviewedGameInfo(context, archivedGame, mySide),
                        ply: san != null ? ply : null,
                        san: san,
                        options: options,
                        path: analysisState.currentPath,
                        verdict: analysisVerdict(analysisState.currentNode.nags),
                        initialTab: ply >= mainlineLastPly(analysisState)
                            ? ReviewSheetTab.game
                            : ReviewSheetTab.move,
                      ),
              ),
            // Knightly: Auto-tag in the engine switch's place (the engine is switched from the
            // menu), on the user's own games, when they tag them themselves: when Knightly tags
            // them, the computer analysis tags the game.
            if (archivedGame != null &&
                mySide != null &&
                ref.watch(autoTagSettingsProvider.select((s) => s.mode)) != TagMode.automatically)
              AutoTagBarButton(gameId: archivedGame.id),
          ],
        ),
        BottomBarGroup(
          children: [
            RepeatButton(
              onLongPress: analysisState.canGoBack
                  ? () => _moveBackward(ref, fastSeek: true)
                  : null,
              child: BottomBarButton(
                key: const ValueKey('goto-previous'),
                onTap: analysisState.canGoBack ? () => _moveBackward(ref) : null,
                label: 'Previous',
                icon: CupertinoIcons.chevron_back,
                showTooltip: false,
              ),
            ),
            RepeatButton(
              onLongPress: analysisState.canGoNext ? () => _moveForward(ref, fastSeek: true) : null,
              child: BottomBarButton(
                key: const ValueKey('goto-next'),
                icon: CupertinoIcons.chevron_forward,
                label: context.l10n.next,
                onTap: analysisState.canGoNext ? () => _moveForward(ref) : null,
                showTooltip: false,
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _moveForward(WidgetRef ref, {bool fastSeek = false}) =>
      ref.read(analysisControllerProvider(options).notifier).userNext(fastSeek: fastSeek);

  void _moveBackward(WidgetRef ref, {bool fastSeek = false}) =>
      ref.read(analysisControllerProvider(options).notifier).userPrevious(fastSeek: fastSeek);

  Future<void> _showAnalysisMenu(BuildContext context, WidgetRef ref) {
    final analysisState = ref.read(analysisControllerProvider(options)).requireValue;
    final evalPrefs = ref.watch(engineEvaluationPreferencesProvider);
    final authUser = ref.read(authControllerProvider);
    final mySide = authUser != null
        ? analysisState.archivedGame?.playerSideOf(authUser.user.id)
        : null;

    final engineOn = analysisState.isEngineAvailable(evalPrefs);
    return showAdaptiveActionSheet(
      context: context,
      actions: [
        // Knightly: the engine is switched here, first: the bottom bar has Tag and Auto-tag in its
        // place.
        if (analysisState.isEngineAllowed) ...[
          BottomSheetAction(
            leading: const Icon(Icons.memory),
            makeLabel: (context) => Text(engineOn ? 'Engine: on' : 'Engine: off'),
            trailing: IgnorePointer(
              child: Switch.adaptive(value: engineOn, onChanged: (_) {}),
            ),
            onPressed: () => ref.read(analysisControllerProvider(options).notifier).toggleEngine(),
          ),
          if (engineOn)
            BottomSheetAction(
              leading: const Icon(Icons.add),
              makeLabel: (context) => const Text('Engine: go deeper'),
              onPressed: () => ref
                  .read(analysisControllerProvider(options).notifier)
                  .requestEval(goDeeper: true),
            ),
        ],
        BottomSheetAction(
          leading: const Icon(Icons.settings_outlined),
          makeLabel: (context) => Text(context.l10n.settingsSettings),
          onPressed: () =>
              Navigator.of(context).push(AnalysisSettingsScreen.buildRoute(options: options)),
        ),
        BottomSheetAction(
          leading: const Icon(Icons.swap_vert),
          makeLabel: (context) => Text(context.l10n.flipBoard),
          onPressed: () => ref.read(analysisControllerProvider(options).notifier).toggleBoard(),
        ),
        if (analysisState.archivedGame case final game? when mySide != null)
          BottomSheetAction(
            leading: const Icon(Icons.edit_note),
            makeLabel: (context) => const Text('Review this game'),
            // The review sheet on its Game tab: game tags and tagged moves.
            onPressed: () => showReviewSheet(
              context,
              ref,
              info: reviewedGameInfo(context, game, mySide),
              ply: analysisState.isOnMainline && analysisState.currentNode.sanMove != null
                  ? analysisState.currentPosition.ply
                  : null,
              san: analysisState.isOnMainline ? analysisState.currentNode.sanMove?.san : null,
              options: options,
              path: analysisState.currentPath,
              initialTab: ReviewSheetTab.game,
            ),
          ),
        if (options case Standalone()) ...[
          // Only allow changing the variant if this is standalone analysis entered from the home screen,
          // but not for any other case like puzzle analysis or an active correspondence game.
          BottomSheetAction(
            leading: const Icon(Icons.category_outlined),
            makeLabel: (context) => Text(context.l10n.variant),
            onPressed: () => showChoicePicker<Variant>(
              context,
              choices: readSupportedVariants
                  .where(
                    (variant) => variant != Variant.fromPosition && variant != Variant.chess960,
                  )
                  .toList(),
              selectedItem: analysisState.variant,
              labelBuilder: (variant) => VariantLabel(variant),
              onSelectedItemChanged: (Variant variant) =>
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    ref
                        .read(analysisControllerProvider(options).notifier)
                        .clearSavedStandaloneAnalysis();
                    Navigator.of(context).pushReplacementHidingTabBar(
                      buildScreenRoute<dynamic>(
                        screen: AnalysisScreen(
                          options: (options as Standalone).copyWith(variant: variant),
                        ),
                        transitionDuration: Duration.zero,
                      ),
                    );
                  }),
            ),
          ),
        ],
        if (analysisState.isEngineAvailable(evalPrefs) && analysisState.canShowThreat)
          BottomSheetAction(
            leading: const Icon(Icons.gpp_maybe_outlined),
            makeLabel: (context) => Text(
              analysisState.engineInThreatMode
                  ? context.l10n.mobileStopShowingThreat
                  : context.l10n.showThreat,
            ),
            onPressed: () =>
                ref.read(analysisControllerProvider(options).notifier).toggleEngineThreatMode(),
          ),
        if (options case ArchivedGame())
          if (analysisState.canRequestServerAnalysis)
            BottomSheetAction(
              leading: const Icon(Icons.memory_outlined),
              makeLabel: (context) => Text(context.l10n.requestAComputerAnalysis),
              onPressed: () {
                if (authUser == null) {
                  showSnackBar(context, context.l10n.youNeedAnAccountToDoThat);
                  return;
                }
                ref
                    .read(analysisControllerProvider(options).notifier)
                    .requestServerAnalysis()
                    .catchError((Object e) {
                      if (context.mounted) {
                        showSnackBar(context, e.toString(), type: SnackBarType.error);
                      }
                    });
                tabController.animateTo(2);
              },
            ),
        if (options case ArchivedGame())
          if (analysisState.isComputerAnalysisAllowed)
            if (mySide != null)
              BottomSheetAction(
                leading: const Icon(Icons.school_outlined),
                makeLabel: (context) => Text(context.l10n.learnFromYourMistakes),
                onPressed: () => Navigator.of(context).push(
                  RetroScreen.buildRoute((id: options.gameId!, initialSide: analysisState.pov)),
                ),
              )
            else ...[
              BottomSheetAction(
                leading: const Icon(Icons.school_outlined),
                makeLabel: (context) => Text(context.l10n.reviewWhiteMistakes),
                onPressed: () => Navigator.of(context)
                    .push(RetroScreen.buildRoute((id: options.gameId!, initialSide: Side.white))),
              ),
              BottomSheetAction(
                leading: const Icon(Icons.school_outlined),
                makeLabel: (context) => Text(context.l10n.reviewBlackMistakes),
                onPressed: () => Navigator.of(context)
                    .push(RetroScreen.buildRoute((id: options.gameId!, initialSide: Side.black))),
              ),
            ],
        // board editor can be used to quickly analyze a position, so engine must be allowed to access
        if (analysisState.isComputerAnalysisAllowed) ...[
          BottomSheetAction(
            leading: const Icon(Icons.edit_outlined),
            makeLabel: (context) => Text(context.l10n.boardEditor),
            onPressed: () => openBoardEditor(
              context,
              analysisState.variant,
              analysisState.currentPosition.fen,
              analysisState.pov,
            ),
          ),
          // Knightly: the position on the board becomes one of the user's puzzles.
          if (authUser != null && analysisState.variant == Variant.standard)
            BottomSheetAction(
              leading: const Icon(Icons.extension_outlined),
              makeLabel: (context) => const Text('Make a puzzle'),
              onPressed: () =>
                  Navigator.of(context)
                      .push(NewPuzzleScreen.buildRoute(fen: analysisState.currentPosition.fen)),
            ),
          BottomSheetAction(
            leading: const Icon(Icons.play_arrow_outlined),
            makeLabel: (context) => Text(context.l10n.continueFromHere),
            onPressed: () => showContinueFromHereMenu(
              context,
              analysisState.variant,
              analysisState.currentPosition.fen,
            ),
          ),
          if (authUser != null)
            BottomSheetAction(
              leading: const Icon(Icons.library_add_outlined),
              makeLabel: (context) => Text(context.l10n.mobileAddToStudy),
              onPressed: () => Navigator.of(context).push(
                AddPgnToStudyScreen.buildRoute(
                  pgn: ref.read(analysisControllerProvider(options).notifier).makeExportPgn(),
                  orientation: analysisState.pov,
                ),
              ),
            ),
        ],
        // On its own, last: it can't be undone.
        if (options case Standalone())
          BottomSheetAction(
            leading: const Icon(Icons.delete_outline),
            makeLabel: (context) => Text(context.l10n.clearLocalData),
            onPressed: () async {
              final confirmed = await showAdaptiveDialog<bool>(
                context: context,
                builder: (context) => AlertDialog.adaptive(
                  title: Text('${context.l10n.clearLocalData}?'),
                  content: const Text('The moves and comments of this board are deleted.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(context.l10n.cancel),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(context.l10n.clearLocalData),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                ref
                    .read(analysisControllerProvider(options).notifier)
                    .clearSavedStandaloneAnalysis();
              }
            },
          ),
      ],
    );
  }
}
