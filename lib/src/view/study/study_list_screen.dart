import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/study/study_filter.dart';
import 'package:lichess_mobile/src/model/study/study_preferences.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/book/book_import_screen.dart';
import 'package:lichess_mobile/src/view/study/create_study_bottom_sheet.dart';
import 'package:lichess_mobile/src/view/study/my_studies_list.dart';
import 'package:lichess_mobile/src/view/study/study_bookmarks_view.dart';
import 'package:lichess_mobile/src/view/study/study_list.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/bottom_search_bar.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_context_menu_button.dart';
import 'package:lichess_mobile/src/widgets/platform_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

/// A screen that displays a paginated list of studies
class const StudyListScreen({final StudyCategory? initialCategory, super.key})
    extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({StudyCategory? initialCategory}) {
    return buildScreenRoute(screen: StudyListScreen(initialCategory: initialCategory));
  }

  @override
  ConsumerState<StudyListScreen> createState() => _StudyListScreenState();
}

class _StudyListScreenState()
    extends ConsumerState<StudyListScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialCategory == StudyCategory.mine ? 1 : 0,
  );
  late StudyCategory category;
  late StudyListOrder order;

  final currentCategoryKey = GlobalKey(debugLabel: 'studyCurrentCategoryKey');

  @override
  void initState() {
    super.initState();
    category = widget.initialCategory ?? StudyCategory.all;
    order = ref.read(studyPreferencesProvider).listOrder;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (currentCategoryKey.currentContext != null) {
        Scrollable.ensureVisible(currentCategoryKey.currentContext!, alignment: 0.5);
      }
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _onStudyOrderChange(StudyListOrder newOrder) {
    setState(() {
      order = newOrder;
    });
    ref.read(studyPreferencesProvider.notifier).setListOrder(newOrder);
  }

  void _showCreateStudySheet(LightUser authUser) {
    showAdaptiveBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheetContext) => CreateStudyBottomSheet(
        user: authUser,
        onFromBook: () {
          Navigator.of(sheetContext).pop();
          Navigator.of(context).push(BookImportScreen.buildRoute());
        },
        onStudyCreated: (context, studyId) =>
            Navigator.of(context)
                .pushHidingTabBar(StudyScreen.buildRoute((id: studyId, initialChapter: null))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authUser = ref.watch(authControllerProvider)?.user;
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    Widget list(StudyCategory category) => StudyList(
      key: ValueKey('study-list-${category.name}'),
      category: category,
      order: order,
      onStudyTap: (context, study) =>
          Navigator.of(context)
              .pushHidingTabBar(StudyScreen.buildRoute((id: study.id, initialChapter: null))),
      searchAction: authUser != null
          ? BottomSearchBarButton(
              onPressed: () => _showCreateStudySheet(authUser),
              icon: const Icon(Icons.add),
              semanticsLabel: context.l10n.studyCreateStudy,
            )
          : null,
    );

    return PlatformScaffold(
      plainList: true,
      appBar: PlatformAppBar(
        title: Text(authUser != null ? context.l10n.studyMenu : context.l10n.studyAllStudies),
        largeTitle: true,
        actions: [
          ContextMenuIconButton(
            consumeOutsideTap: true,
            icon: const Icon(Icons.sort_outlined),
            semanticsLabel: 'Sort studies',
            actions: [
              ContextMenuAction(
                label: context.l10n.studyHot,
                selected: order == StudyListOrder.hot,
                onPressed: () => _onStudyOrderChange(StudyListOrder.hot),
              ),
              ContextMenuAction(
                label: context.l10n.studyDateAddedNewest,
                selected: order == StudyListOrder.newest,
                onPressed: () => _onStudyOrderChange(StudyListOrder.newest),
              ),
              ContextMenuAction(
                label: context.l10n.studyRecentlyUpdated,
                selected: order == StudyListOrder.updated,
                onPressed: () => _onStudyOrderChange(StudyListOrder.updated),
              ),
              ContextMenuAction(
                label: context.l10n.studyMostPopular,
                selected: order == StudyListOrder.popular,
                onPressed: () => _onStudyOrderChange(StudyListOrder.popular),
              ),
            ],
          ),
        ],
        bottom: authUser == null
            ? null
            : PlatformTabBar(controller: _tabs, tabs: const ['All', 'Mine', 'Bookmarked']),
      ),
      body: authUser == null
          ? list(category)
          : TabBarView(
              controller: _tabs,
              // Lichess's studies, the user's own, and their bookmarks.
              children: [list(category), const MyStudiesList(), const BookmarkedStudiesList()],
            ),
      // On iOS, the action is next to the search field at the bottom of the screen.
      floatingActionButton: authUser != null && !isIOS
          ? PlatformFloatingActionButton(
              onPressed: () => _showCreateStudySheet(authUser),
              icon: const Icon(Icons.school_outlined),
              label: context.l10n.studyCreateStudy,
            )
          : null,
    );
  }
}
