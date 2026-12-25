import 'dart:async';

import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_angle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_providers.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_theme.dart';
import 'package:lichess_mobile/src/model/puzzle/streak_storage.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/service/puzzle_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/lichess_icons.dart';
import 'package:lichess_mobile/src/styles/puzzle_icons.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/screen.dart';
import 'package:lichess_mobile/src/utils/string.dart';
import 'package:lichess_mobile/src/view/account/account_menu.dart';
import 'package:lichess_mobile/src/view/learn/learn_menu.dart';
import 'package:lichess_mobile/src/view/puzzle/dashboard_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_history_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_themes_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/storm_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/streak_screen.dart';
import 'package:lichess_mobile/src/view/training/training_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/view/training/your_puzzles_screen.dart';
import 'package:lichess_mobile/src/widgets/board_preview.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/shimmer.dart';
import 'package:lichess_mobile/src/widgets/swipe_actions.dart';
import 'package:material_ui/material_ui.dart';

const _kNumberOfHistoryItemsOnHandset = 8;

/// The themes offered on Train under Start puzzles; all the others are a tap away.
const _kStarterThemes = [
  PuzzleThemeKey.mateIn2,
  PuzzleThemeKey.fork,
  PuzzleThemeKey.pin,
  PuzzleThemeKey.endgame,
  PuzzleThemeKey.opening,
];
const _kNumberOfHistoryItemsOnTablet = 16;

class const PuzzleTabScreen({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The saved batches are only used to show the extra angle previews at the bottom of the list,
    // so a storage failure must not prevent the rest of the tab from being displayed. The listener
    // only fires on state changes, so the user is warned once per failed load.
    ref.listen(savedBatchesProvider, (_, next) {
      if (next case AsyncError(:final error, :final stackTrace)) {
        debugPrint('SEVERE: [PuzzleTabScreen] could not load saved batches; $error\n$stackTrace');
        showSnackBar(context, 'Could not load the puzzles.', type: SnackBarType.error);
      }
    });

    switch (ref.watch(savedBatchesProvider)) {
      case AsyncData(:final value):
        return _MaterialTabBody(value);
      case AsyncError():
        return const _MaterialTabBody(IList.empty());
      case _:
        return const _PuzzleTabScaffold(body: CenterLoadingIndicator());
    }
  }
}

/// Scaffold of the puzzle tab, shared by all states of the [savedBatchesProvider].
class const _PuzzleTabScaffold({required final Widget body}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop) {
          ref.read(currentBottomTabProvider.notifier).state = BottomTab.home;
        }
      },
      child: PlatformScaffold(
        appBar: const PlatformAppBar(
          title: Text('Train'),
          centerTitle: false,
          actions: [AccountMenuButton()],
        ),
        body: body,
      ),
    );
  }
}

class const _MaterialTabBody(final IList<PuzzleAngle> savedAngles) extends ConsumerStatefulWidget {
  @override
  ConsumerState<_MaterialTabBody> createState() => _MaterialTabBodyState();
}

class _MaterialTabBodyState() extends ConsumerState<_MaterialTabBody> {
  final GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();
  late AnimatedListModel<PuzzleAngle> _angles;

  @override
  void initState() {
    super.initState();
    _angles = AnimatedListModel<PuzzleAngle>(
      listKey: _listKey,
      removedItemBuilder: _buildMainListRemovedItem,
      initialItems: widget.savedAngles,
      itemsOffset: 6,
    );
  }

  @override
  void didUpdateWidget(covariant _MaterialTabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKeys = ISet(oldWidget.savedAngles);
    final newKeys = ISet(widget.savedAngles);

    if (oldKeys != newKeys) {
      final missings = oldKeys.difference(newKeys);
      if (missings.isNotEmpty) {
        for (final missing in missings) {
          final index = _angles.indexOf(missing);
          if (index != -1) {
            _angles.removeAt(index);
          }
        }
      }

      final additions = newKeys.difference(oldKeys);
      if (additions.isNotEmpty) {
        for (final addition in additions) {
          _angles.prepend(addition);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTablet = isTabletOrLarger(context);

    Widget buildItem(BuildContext context, int index, Animation<double> animation) =>
        _buildMainListItem(context, index, animation, (index) => _angles[index]);

    return _PuzzleTabScaffold(
      body: SwipeActionsScope(
        child: isTablet
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AnimatedList(
                      key: _listKey,
                      initialItemCount: _angles.length,
                      controller: trainScrollController,
                      itemBuilder: buildItem,
                    ),
                  ),
                  Expanded(child: ListView(children: const [PuzzleHistoryWidget()])),
                ],
              )
            : AnimatedList(
                key: _listKey,
                controller: trainScrollController,
                initialItemCount: _angles.length,
                itemBuilder: buildItem,
              ),
      ),
    );
  }
}

Widget _buildMainListItem(
  BuildContext context,
  int index,
  Animation<double> animation,
  PuzzleAngle Function(int index) getAngle,
) {
  switch (index) {
    case 0:
      return const _PuzzleHeadline();
    case 1:
      return const Padding(padding: Styles.bodySectionPadding, child: DailyPuzzle());
    case 2:
      // Start puzzles (a healthy mix), and a few themes to start from instead.
      return Padding(
        padding: Styles.bodySectionPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              key: const ValueKey('start-puzzles'),
              onPressed: () => Navigator.of(context).pushHidingTabBar(
                PuzzleScreen.buildRoute(angle: const PuzzleTheme(PuzzleThemeKey.mix)),
              ),
              child: const Text('Start puzzles'),
            ),
            const SizedBox(height: 16.0),
            ListSectionHeader(
              title: Text(context.l10n.puzzlePuzzleThemes),
              onTap: () => Navigator.of(context).push(PuzzleThemesScreen.buildRoute()),
            ),
            const SizedBox(height: 8.0),
            Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: [
                for (final key in _kStarterThemes)
                  ActionChip(
                    label: Text(key.l10n(context.l10n).name),
                    onPressed: () =>
                        Navigator.of(context)
                            .pushHidingTabBar(PuzzleScreen.buildRoute(angle: PuzzleTheme(key))),
                  ),
              ],
            ),
          ],
        ),
      );
    case 3:
      return const _PuzzleMenu();
    case 4:
      return const LearnMenu();
    case 5:
      return PuzzleAnglePreview(
        angle: const PuzzleTheme(PuzzleThemeKey.mix),
        onTap: () {
          Navigator.of(
            context,
          ).pushHidingTabBar(PuzzleScreen.buildRoute(angle: const PuzzleTheme(PuzzleThemeKey.mix)));
        },
      );
    default:
      final angle = getAngle(index);
      return PuzzleAnglePreview(
        angle: angle,
        onTap: () {
          Navigator.of(context).pushHidingTabBar(PuzzleScreen.buildRoute(angle: angle));
        },
      );
  }
}

Widget _buildMainListRemovedItem(
  PuzzleAngle angle,
  BuildContext context,
  Animation<double> animation,
) {
  return SizeTransition(
    sizeFactor: animation,
    child: PuzzleAnglePreview(angle: angle),
  );
}

class const _PuzzleMenuListTile({
  required final IconData icon,
  required final String title,
  required final String subtitle,

  /// The best score, shown on the right (Streak and Storm).
  final String? best,

  /// Shown on the right instead of [best] or the chevron, e.g. a Start button.
  final Widget? trailing,
  final VoidCallback? onTap,
  final bool enabled = true,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return ListTile(
      enabled: enabled,
      leading: Icon(icon, color: scheme.primary),
      title: Text(title, style: Styles.mainListTileTitle),
      subtitle: Text(subtitle, maxLines: 3),
      trailing:
          trailing ??
          (best != null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      best!,
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 17,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text('best', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                )
              : Theme.of(context).platform == TargetPlatform.iOS
              ? const CupertinoListTileChevron()
              : null),
      onTap: onTap,
    );
  }
}

class const _PuzzleMenu() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isDeviceOnlineProvider);
    final authUser = ref.watch(authControllerProvider);
    final stormBest = authUser == null
        ? null
        : ref.watch(stormDashboardProvider(authUser.user.id)).value?.highScore.allTime;
    final streakBest = authUser == null
        ? null
        : ref.watch(accountProvider).value?.perfs[Perf.streak]?.rating;

    final yourPuzzles = authUser == null ? null : ref.watch(yourPuzzlesProvider).value;
    final modes = ListSection(
      hasLeading: true,
      header: const Text('Modes'),
      children: [
        _PuzzleMenuListTile(
          enabled: isOnline,
          icon: LichessIcons.streak,
          title: 'Puzzle Streak',
          // The best run on lichess, as Storm's best, or the run going on if higher (it's saved on
          // the phone until it ends; signed out, it's all there is).
          best: switch ([?streakBest, ?ref.watch(savedStreakScoreProvider).value]) {
            final scores when scores.any((score) => score > 0) => '${scores.max}',
            _ => null,
          },
          subtitle:
              context.l10n.puzzleStreakDescription.characters
                  .takeWhile((c) => c != '.')
                  .toString() +
              (context.l10n.puzzleStreakDescription.contains('.') ? '.' : ''),
          onTap: isOnline
              ? () {
                  Navigator.of(context).pushHidingTabBar(StreakScreen.buildRoute());
                }
              : null,
        ),
        _PuzzleMenuListTile(
          enabled: isOnline,
          icon: LichessIcons.storm,
          title: 'Puzzle Storm',
          subtitle: context.l10n.mobilePuzzleStormSubtitle,
          best: stormBest != null && stormBest > 0 ? '$stormBest' : null,
          onTap: isOnline
              ? () {
                  Navigator.of(context).pushHidingTabBar(StormScreen.buildRoute());
                }
              : null,
        ),
        if (authUser != null) ...[
          _PuzzleMenuListTile(
            icon: Icons.assessment_outlined,
            title: context.l10n.puzzlePuzzleDashboard,
            subtitle: context.l10n.puzzlePuzzleDashboardDescription,
            enabled: isOnline,
            onTap: isOnline
                ? () => Navigator.of(context).push(PuzzleDashboardScreen.buildRoute())
                : null,
          ),
          _PuzzleMenuListTile(
            icon: Icons.history_outlined,
            title: context.l10n.puzzleHistory,
            subtitle: context.l10n.mobilePuzzleHistoryDescription,
            enabled: isOnline,
            onTap: isOnline
                ? () => Navigator.of(context).pushHidingTabBar(PuzzleHistoryScreen.buildRoute())
                : null,
          ),
        ],
      ],
    );
    if (authUser == null) return modes;

    // Knightly: the user's own puzzles (from their games, screenshots, books), and adding one.
    final due = yourPuzzles?.toReview ?? const IListConst<TrainingCard>([]);
    PuzzleCounts countsOf(Iterable<TrainingKind> kinds) {
      final all = [for (final kind in kinds) ?yourPuzzles?.byKind[kind]];
      return (
        total: all.fold(0, (n, c) => n + c.total),
        due: all.fold(0, (n, c) => n + c.due),
        learning: all.fold(0, (n, c) => n + c.learning),
        learnt: all.fold(0, (n, c) => n + c.learnt),
      );
    }

    String countsLine(PuzzleCounts counts, String what) =>
        ['${counts.total}', if (counts.due > 0) '${counts.due} due', what].join(' · ');
    final games = countsOf([TrainingKind.mistake]);
    final imported = countsOf([TrainingKind.imported, TrainingKind.book]);
    final total = countsOf(kPuzzleKinds);
    Future<void> reviewDue() async {
      await Navigator.of(context).pushHidingTabBar(
        TrainingSessionScreen.buildRoute(
          cardIds: [for (final card in due) card.id].toIList(),
          title: 'Due today',
        ),
      );
      ref.invalidate(yourPuzzlesProvider);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        modes,
        ListSection(
          key: const ValueKey('train-your-puzzles'),
          hasLeading: true,
          header: const Text('Your puzzles'),
          headerTrailing: due.isEmpty ? null : Text('${due.length} due'),
          children: [
            _PuzzleMenuListTile(
              key: const ValueKey('train-due-today'),
              icon: Icons.replay,
              title: 'Due today',
              subtitle: due.isEmpty
                  ? 'Nothing due right now'
                  : [
                      if (games.due > 0) '${games.due} from your games',
                      if (imported.due > 0) '${imported.due} imported',
                    ].join(' · '),
              trailing: due.isEmpty
                  ? null
                  : FilledButton(
                      key: const ValueKey('train-due-start'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      onPressed: () => unawaited(reviewDue()),
                      child: const Text('Start'),
                    ),
              onTap: due.isEmpty ? null : () => unawaited(reviewDue()),
            ),
            _PuzzleMenuListTile(
              key: const ValueKey('train-from-games'),
              icon: LichessIcons.crossed_swords,
              title: 'From your games',
              subtitle: countsLine(games, 'your mistakes'),
              onTap: () => Navigator.of(context).push(FromYourGamesScreen.buildRoute()),
            ),
            _PuzzleMenuListTile(
              key: const ValueKey('train-imported'),
              icon: Icons.upload_outlined,
              title: 'Imported',
              subtitle: countsLine(imported, 'screenshots and books'),
              onTap: () => Navigator.of(context).push(ImportedPuzzlesScreen.buildRoute()),
            ),
            _PuzzleMenuListTile(
              key: const ValueKey('train-all-puzzles'),
              icon: Icons.track_changes,
              title: 'All your puzzles',
              subtitle: '${total.total} · missed most, edit, delete',
              onTap: () => Navigator.of(context).push(YourPuzzlesScreen.buildRoute()),
            ),
          ],
        ),
        const AddPuzzleSection(),
      ],
    );
  }
}

class const PuzzleHistoryWidget({final bool showHeader = true}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncData = ref.watch(puzzleRecentActivityProvider);
    final isTablet = isTabletOrLarger(context);
    return asyncData.when(
      data: (recentActivity) {
        if (recentActivity == null) {
          return const SizedBox.shrink();
        }
        if (recentActivity.isEmpty) {
          return ListSection(
            header: showHeader ? Text(context.l10n.puzzleHistory) : null,
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 8.0),
                  child: Text(context.l10n.puzzleNoPuzzlesToShow),
                ),
              ),
            ],
          );
        }

        final maxItems = isTablet
            ? _kNumberOfHistoryItemsOnTablet
            : _kNumberOfHistoryItemsOnHandset;

        return ListSection(
          backgroundColor: Colors.transparent,
          clipBehavior: Clip.none,
          header: showHeader ? Text(context.l10n.puzzleHistory) : null,
          onHeaderTap: showHeader
              ? () => Navigator.of(context).push(PuzzleHistoryScreen.buildRoute())
              : null,
          children: [PuzzleHistoryPreview(recentActivity.take(maxItems).toIList(), maxRows: 5)],
        );
      },
      error: (e, s) {
        debugPrint('SEVERE: [PuzzleHistoryWidget] could not load puzzle history');
        return const Padding(
          padding: Styles.bodySectionPadding,
          child: Text('Could not load Puzzle history.'),
        );
      },
      loading: () => Shimmer(
        child: ShimmerLoading(
          isLoading: true,
          child: ListSection.loading(itemsNumber: 5, header: true),
        ),
      ),
    );
  }
}

/// The top of Train: "Puzzles", with the puzzle rating on the right in large serif and its recent
/// change (with ratings hidden: the puzzles solved).
class const _PuzzleHeadline() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final perf = ref.watch(accountProvider).value?.perfs[Perf.puzzle];
    final showRatings = switch (ref.watch(showRatingsPrefProvider)) {
      AsyncData(:final value) => value != ShowRatings.no,
      _ => false,
    };
    final solved = ref.watch(progressionProvider).value?.puzzlesSolved;
    final progress = perf?.progression ?? 0;
    final (value, label) = showRatings && perf != null
        ? (
            '${perf.rating}',
            progress == 0
                ? 'puzzle rating'
                : 'puzzle rating · ${progress > 0 ? '+' : '−'}${progress.abs()} recently',
          )
        : solved != null
        ? ('$solved', 'puzzles solved')
        : (null, null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 0.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(
              'Puzzles',
              style: TextStyle(
                fontFamily: Mono.serif,
                fontSize: 34,
                height: 1.05,
                color: scheme.onSurface,
              ),
            ),
          ),
          if (value != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  value,
                  key: const ValueKey('puzzle-headline-value'),
                  style: TextStyle(
                    fontFamily: Mono.serif,
                    fontSize: 30,
                    height: 1.0,
                    color: scheme.onSurface,
                  ),
                ),
                Text(label!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
        ],
      ),
    );
  }
}

/// Lichess's puzzle of the day: the position, whose move it is, whether it's solved, and Solve.
class const DailyPuzzle({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isDeviceOnlineProvider);
    final puzzle = ref.watch(dailyPuzzleProvider);
    // Solved: this puzzle, not the day's task (a puzzle of the day still shown the next day was
    // marked solved once the day's task was done).
    final shownId = puzzle.value?.puzzle.id;
    final isSolved = shownId != null && (ref.watch(puzzleSolvedProvider(shownId)).value ?? false);

    return puzzle.when(
      data: (data) {
        final preview = PuzzlePreview.fromPuzzle(data);
        final scheme = ColorScheme.of(context);
        void open() {
          if (!context.mounted) return;
          Navigator.of(context).pushHidingTabBar(
            PuzzleScreen.buildRoute(angle: const PuzzleTheme(PuzzleThemeKey.mix), puzzle: data),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListSectionHeader(
              title: Text(context.l10n.puzzlePuzzleOfTheDay),
              trailing: Text('Rating ${data.puzzle.rating}'),
            ),
            SmallBoardPreview(
              padding: const EdgeInsets.symmetric(vertical: 10.0),
              orientation: preview.orientation,
              fen: preview.initialFen,
              lastMove: preview.initialMove,
              description: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    data.puzzle.sideToMove == Side.white
                        ? context.l10n.whitePlays
                        : context.l10n.blackPlays,
                    style: TextTheme.of(context).headlineSmall?.copyWith(height: 1.1),
                  ),
                  const SizedBox(height: 4.0),
                  Text(
                    isSolved
                        ? 'Solved'
                        : context.l10n.puzzlePlayedXTimes(data.puzzle.plays).localizeNumbers(),
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10.0),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(72, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    ),
                    onPressed: open,
                    child: Text(isSolved ? 'See again' : 'Solve'),
                  ),
                ],
              ),
              onTap: open,
            ),
          ],
        );
      },
      loading: () => isOnline
          ? const Shimmer(
              child: ShimmerLoading(isLoading: true, child: SmallBoardPreview.loading()),
            )
          : const SizedBox.shrink(),
      error: (error, _) {
        return isOnline
            ? const Padding(
                padding: Styles.bodySectionPadding,
                child: Text('Could not load the daily puzzle.'),
              )
            : const SizedBox.shrink();
      },
    );
  }
}

/// A widget that displays a preview of a puzzle angle batch.
class const PuzzleAnglePreview({
  required final PuzzleAngle angle,
  final VoidCallback? onTap,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final puzzle = ref.watch(nextPuzzlePreviewProvider(angle));
    final flatOpenings = ref.watch(flatOpeningsListProvider);
    final isOnline = ref.watch(isDeviceOnlineProvider);
    // Only useful offline: online the queue is refilled as puzzles are solved, so the number of
    // puzzles left says nothing about what the user can still do.
    final savedCount = ref.watch(savedBatchNbUnsolvedProvider(angle)).value ?? 0;

    Widget buildPuzzlePreview(Puzzle? puzzle, {bool loading = false}) {
      final preview = puzzle != null ? PuzzlePreview.fromPuzzle(puzzle) : null;

      return loading
          ? const Shimmer(
              child: ShimmerLoading(isLoading: true, child: SmallBoardPreview.loading()),
            )
          : SwipeActions(
              allowsFullSwipe: false,
              endActions: [
                if (angle != const PuzzleTheme(PuzzleThemeKey.mix))
                  SwipeAction(
                    icon: Icons.delete,
                    onPressed: () async {
                      final service = await ref.read(puzzleServiceProvider.future);
                      if (context.mounted) {
                        await service.deleteBatch(
                          userId: ref.read(authControllerProvider)?.user.id,
                          angle: angle,
                        );
                        ref.invalidate(savedBatchesProvider);
                      }
                    },
                    backgroundColor: context.lichessColors.red,
                    foregroundColor: Colors.white,
                    label: context.l10n.delete,
                  ),
              ],
              child: SmallBoardPreview(
                orientation: preview?.orientation ?? Side.white,
                fen: preview?.initialFen ?? kEmptyFEN,
                lastMove: preview?.initialMove,
                description: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: switch (angle) {
                        PuzzleTheme(:final themeKey) => [
                          Text(
                            themeKey.l10n(context.l10n).name,
                            style: Styles.boardPreviewTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            themeKey.l10n(context.l10n).description,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              height: 1.2,
                              fontSize: 12.0,
                              color: DefaultTextStyle.of(context).style.color
                                  ?.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                        PuzzleOpening(key: final openingKey) => [
                          Text(
                            flatOpenings.value
                                    ?.firstWhere(
                                      (o) => o.key == openingKey,
                                      orElse: () => (
                                        key: openingKey,
                                        name: openingKey.replaceAll('_', ''),
                                        count: 0,
                                      ),
                                    )
                                    .name ??
                                openingKey.replaceAll('_', ' '),
                            style: Styles.boardPreviewTitle,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      },
                    ),
                    Row(
                      children: [
                        Icon(
                          switch (angle) {
                            PuzzleTheme(:final themeKey) => themeKey.icon,
                            PuzzleOpening() => PuzzleIcons.opening,
                          },
                          size: 34,
                          color: DefaultTextStyle.of(context).style.color?.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 8),
                        if (puzzle != null)
                          Flexible(
                            child: Column(
                              mainAxisSize: .min,
                              crossAxisAlignment: .start,
                              children: [
                                Text(
                                  puzzle.puzzle.sideToMove == Side.white
                                      ? context.l10n.whitePlays
                                      : context.l10n.blackPlays,
                                  style: TextStyle(color: textShade(context, 0.9)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (!isOnline && savedCount > 0)
                                  Text(
                                    '$savedCount',
                                    style: TextStyle(
                                      fontSize: Theme.of(context).textTheme.bodySmall?.fontSize,
                                      color: textShade(context, Styles.subtitleOpacity),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          )
                        else
                          Flexible(
                            child: Text(
                              isOnline
                                  // The queue is only refilled when a puzzle is opened, so an empty
                                  // one online is not a dead end.
                                  ? 'Tap to fetch new puzzles.'
                                  : 'No puzzles available, please go online to fetch them.',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                // Tappable even with an empty queue: the puzzle screen is what fetches new puzzles.
                onTap: onTap,
              ),
            );
    }

    return switch (puzzle) {
      AsyncData(:final value) => buildPuzzlePreview(value),
      // A storage failure leaves nothing to preview, but the angle can still be opened.
      AsyncError() => buildPuzzlePreview(null),
      _ => buildPuzzlePreview(null, loading: true),
    };
  }
}
