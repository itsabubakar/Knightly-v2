import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/study/study_controller.dart';
import 'package:lichess_mobile/src/styles/lichess_icons.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/view/coordinate_training/coordinate_training_screen.dart';
import 'package:lichess_mobile/src/view/learn/learn_screen.dart';
import 'package:lichess_mobile/src/view/practice/practice_screen.dart';
import 'package:lichess_mobile/src/view/study/study_list_screen.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/view/study_tracker/study_tracker_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// The learning section of the Train tab: studies, books, the analysis board, the study timer,
/// practice, coordinates and chess basics.
///
/// Study opens the study last opened, where it was left; All studies opens the list.
class const LearnMenu({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lastStudy = ref.watch(lastStudyProvider);
    final chevron = Theme.of(context).platform == TargetPlatform.iOS
        ? const CupertinoListTileChevron()
        : null;
    void openList() => Navigator.of(context).pushHidingTabBar(StudyListScreen.buildRoute());
    return ListTileTheme.merge(
      iconColor: Theme.of(context).colorScheme.primary,
      child: ListSection(
        hasLeading: true,
        header: const Text('Learn'),
        children: [
          ListTile(
            key: const ValueKey('learn-study'),
            leading: const Icon(Icons.local_library_outlined),
            trailing: chevron,
            title: Text(context.l10n.studyMenu, style: Styles.callout),
            subtitle: lastStudy == null
                ? null
                : Text('Continue: ${lastStudy.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: lastStudy == null
                ? openList
                : () => Navigator.of(context).pushHidingTabBar(
                    StudyScreen.buildRoute((id: lastStudy.id, initialChapter: null)),
                  ),
          ),
          if (lastStudy != null)
            ListTile(
              key: const ValueKey('learn-all-studies'),
              leading: const Icon(Icons.list),
              trailing: chevron,
              title: const Text('All studies', style: Styles.callout),
              onTap: openList,
            ),
          ListTile(
            key: const ValueKey('learn-books'),
            leading: const Icon(Icons.menu_book_outlined),
            trailing: chevron,
            title: const Text('Books', style: Styles.callout),
            subtitle: const Text('Read EPUB chess books, see their moves on a board'),
            onTap: () => Navigator.of(context).push(BooksScreen.buildRoute()),
          ),
          // A shortcut: its main home is the Profile tab's tools. Its time counts as analysis.
          ListTile(
            key: const ValueKey('learn-analysis-board'),
            leading: const Icon(Icons.biotech),
            trailing: chevron,
            title: const Text('Analysis board', style: Styles.callout),
            subtitle: const Text('Time counts as analysis'),
            onTap: () => Navigator.of(context).pushHidingTabBar(
              AnalysisScreen.buildRoute(
                const AnalysisOptions.standalone(variant: Variant.standard),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            trailing: chevron,
            title: const Text('Study timer', style: Styles.callout),
            subtitle: const Text('Log a session'),
            onTap: () => Navigator.of(context).push(StudyTrackerScreen.buildRoute()),
          ),
          ListTile(
            leading: const Icon(Icons.fitness_center),
            trailing: chevron,
            title: Text(context.l10n.practice, style: Styles.callout),
            subtitle: const Text('Checkmates and endgames against the computer'),
            onTap: () => Navigator.of(context).push(PracticeScreen.buildRoute()),
          ),
          ListTile(
            leading: const Icon(Icons.where_to_vote_outlined),
            trailing: chevron,
            title: Text(context.l10n.coordinatesCoordinateTraining, style: Styles.callout),
            onTap: () =>
                Navigator.of(context).pushHidingTabBar(CoordinateTrainingScreen.buildRoute()),
          ),
          ListTile(
            leading: const Icon(LichessIcons.chess_pawn),
            trailing: chevron,
            title: Text(context.l10n.chessBasics, style: Styles.callout),
            onTap: () => Navigator.of(context).push(LearnScreen.buildRoute()),
          ),
        ],
      ),
    );
  }
}
