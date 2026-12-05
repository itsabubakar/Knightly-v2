import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/study/study_bookmarks.dart';
import 'package:lichess_mobile/src/model/study/study_controller.dart';
import 'package:lichess_mobile/src/styles/lichess_icons.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/study/study_list_screen.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The bookmarked studies opened most recently (then the ones never opened, latest bookmarked
/// first), each with the chapter it was on and when; with a link to all of them. Without
/// bookmarks, says how to add one.
class const BookmarkedStudiesSection({final int maxItems = 3, super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(studyBookmarksProvider);
    if (bookmarks.isEmpty) {
      final scheme = ColorScheme.of(context);
      return Padding(
        padding: Styles.bodySectionPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListSectionHeader(title: Text('Bookmarked studies')),
            const SizedBox(height: 4.0),
            Text(
              'No bookmarked studies yet. Open a study and choose "Bookmark" in its menu: the ones '
              'you open most recently show here.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => Navigator.of(context).push(StudyListScreen.buildRoute()),
                child: const Text('Browse studies →'),
              ),
            ),
          ],
        ),
      );
    }
    final opened = {
      for (final bookmark in bookmarks)
        bookmark.id: ref.watch(studyLastOpenedProvider(bookmark.id)),
    };
    // Sorted by last opened; the sort is stable, so the never opened keep the bookmarks' order.
    final sorted = bookmarks.sortOrdered((a, b) {
      final aOpened = opened[a.id]?.openedAt;
      final bOpened = opened[b.id]?.openedAt;
      if (aOpened == null || bOpened == null) {
        return aOpened == null ? (bOpened == null ? 0 : 1) : -1;
      }
      return bOpened.compareTo(aOpened);
    });
    return ListSection(
      margin: Styles.bodySectionPadding,
      header: const Text('Bookmarked studies'),
      onHeaderTap: () => Navigator.of(context).push(BookmarkedStudiesScreen.buildRoute()),
      hasLeading: true,
      children: [
        for (final bookmark in sorted.take(maxItems))
          BookmarkedStudyTile(bookmark: bookmark, lastOpened: opened[bookmark.id]),
      ],
    );
  }
}

/// A bookmarked study; opens it on tap. Its timer button starts a study timer (countdown or
/// stopwatch) for it, then opens it.
class const BookmarkedStudyTile({
  required final StudyBookmark bookmark,
  final Widget? trailing,

  /// When it was last opened: shown as "Chapter N of M · Opened …" with the chapter progress.
  final StudyLastOpened? lastOpened,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    void openStudy() =>
        Navigator.of(context)
            .pushHidingTabBar(StudyScreen.buildRoute((id: bookmark.id, initialChapter: null)));
    return ListTile(
      leading: Icon(LichessIcons.study, color: ColorScheme.of(context).primary),
      title: Text(bookmark.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: lastOpened == null
          ? Text(
              [
                if (bookmark.ownerName != null) bookmark.ownerName!,
                context.l10n.studyNbChapters(bookmark.nbChapters),
              ].join(' · '),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chapter ${lastOpened!.chapterIndex + 1} of ${bookmark.nbChapters} · '
                  'Opened ${relativeDate(context.l10n, lastOpened!.openedAt)}',
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6.0),
                  child: SizedBox(
                    width: 120,
                    child: LinearProgressIndicator(
                      value: bookmark.nbChapters == 0
                          ? 0
                          : (lastOpened!.chapterIndex + 1) / bookmark.nbChapters,
                      minHeight: 2,
                      borderRadius: BorderRadius.zero,
                    ),
                  ),
                ),
              ],
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          trailing ??
              (Theme.of(context).platform == TargetPlatform.iOS
                  ? const CupertinoListTileChevron()
                  : const SizedBox.shrink()),
        ],
      ),
      onTap: openStudy,
    );
  }
}

/// All the bookmarked studies, most recent first, each with a button to remove its bookmark.
class const BookmarkedStudiesScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() {
    return buildScreenRoute(screen: const BookmarkedStudiesScreen());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => const PlatformScaffold(
    appBar: PlatformAppBar(title: Text('Bookmarked studies')),
    body: BookmarkedStudiesList(),
  );
}

/// The bookmarked studies, each with a button to remove its bookmark: the Bookmarked tab of the
/// studies, and the Bookmarked studies screen.
class const BookmarkedStudiesList({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(studyBookmarksProvider);
    return bookmarks.isEmpty
        ? const Center(
            child: Padding(
              padding: Styles.bodyPadding,
              child: Text(
                'No bookmarked studies yet. Open a study and choose "Bookmark" in its menu.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        : ListView(
            children: [
              ListSection(
                hasLeading: true,
                children: [
                  for (final bookmark in bookmarks)
                    BookmarkedStudyTile(
                      bookmark: bookmark,
                      trailing: IconButton(
                        tooltip: 'Remove bookmark',
                        icon: const Icon(Icons.bookmark_remove_outlined),
                        onPressed: () =>
                            ref.read(studyBookmarksProvider.notifier).remove(bookmark.id),
                      ),
                    ),
                ],
              ),
            ],
          );
  }
}
