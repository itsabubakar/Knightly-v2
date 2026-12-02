import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/common/preloaded_data.dart';
import 'package:lichess_mobile/src/model/knightly/knightly_backup.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/account/account_menu.dart';
import 'package:lichess_mobile/src/view/account/profile_screen.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/blog/blog_screen.dart';
import 'package:lichess_mobile/src/view/blog/saved_articles_screen.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/view/clock/clock_tool_screen.dart';
import 'package:lichess_mobile/src/view/explorer/opening_explorer_screen.dart';
import 'package:lichess_mobile/src/view/home/following_carousel.dart';
import 'package:lichess_mobile/src/view/more/import_pgn_screen.dart';
import 'package:lichess_mobile/src/view/relation/friend_screen.dart';
import 'package:lichess_mobile/src/view/settings/backup_screen.dart';
import 'package:lichess_mobile/src/view/settings/settings_screen.dart';
import 'package:lichess_mobile/src/view/study_tracker/study_tracker_screen.dart';
import 'package:lichess_mobile/src/view/user/player_screen.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/knightly_message.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:lichess_mobile/src/widgets/user.dart';
import 'package:material_ui/material_ui.dart';

class const MoreTabScreen({super.key}) extends ConsumerWidget {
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
        appBar: PlatformAppBar(
          title: Text(context.l10n.profile),
          centerTitle: false,
          actions: const [AccountMenuButton()],
        ),
        body: const _Body(),
      ),
    );
  }
}

class const _Body() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isDeviceOnlineProvider);
    final authUser = ref.watch(authControllerProvider);
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final chevron = isIOS ? const CupertinoListTileChevron() : null;
    final progression = ref.watch(progressionProvider).value;
    final nbSavedArticles = ref.watch(savedArticlesProvider.select((articles) => articles.length));
    final following = authUser != null ? ref.watch(followingCarouselProvider).value : null;

    void openExplorer() {
      if (authUser == null) {
        showSnackBar(context, context.l10n.youNeedAnAccountToDoThat);
        return;
      }
      Navigator.of(context).pushHidingTabBar(
        OpeningExplorerScreen.buildRoute(
          const AnalysisOptions.pgn(
            id: StringId('standalone_opening_explorer'),
            orientation: Side.white,
            pgn: '',
            isComputerAnalysisAllowed: false,
            variant: Variant.standard,
          ),
        ),
      );
    }

    return ListView(
      controller: profileScrollController,
      children: [
        if (authUser != null) const _ProfileHeader(),
        ListSection(
          header: const Text('You'),
          hasLeading: true,
          children: [
            if (authUser != null)
              ListTile(
                leading: const Icon(Icons.person_outlined),
                title: Text(context.l10n.profile),
                subtitle: const Text('Rating history, all games, bookmarks'),
                trailing: chevron,
                enabled: isOnline,
                onTap: () => Navigator.of(context).push(ProfileScreen.buildRoute()),
              ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Study tracker'),
              subtitle: progression != null
                  ? Text(
                      '${formatStudyTime(progression.studyTime)} study · '
                      '${formatStudyTime(progression.analysisTime)} analysis',
                    )
                  : null,
              trailing: chevron,
              onTap: () => Navigator.of(context).push(StudyTrackerScreen.buildRoute()),
            ),
            ListTile(
              leading: const Icon(Icons.menu_book),
              title: const Text('Blog'),
              subtitle: const Text('Lichess, community, topics'),
              trailing: chevron,
              enabled: isOnline,
              onTap: () => Navigator.of(context).push(BlogScreen.buildRoute()),
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_border),
              title: const Text('Saved articles'),
              subtitle: nbSavedArticles > 0 ? Text('$nbSavedArticles saved') : null,
              trailing: chevron,
              onTap: () => Navigator.of(context).push(SavedArticlesScreen.buildRoute()),
            ),
          ],
        ),
        // The tools, as a grid.
        Padding(
          padding: Styles.bodySectionPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListSectionHeader(title: Text(context.l10n.tools)),
              const SizedBox(height: 6.0),
              _ToolGrid(
                tools: [
                  (
                    icon: Icons.biotech_outlined,
                    label: context.l10n.analysis,
                    onTap: () => Navigator.of(context).pushHidingTabBar(
                      AnalysisScreen.buildRoute(
                        const AnalysisOptions.standalone(variant: Variant.standard),
                      ),
                    ),
                  ),
                  (
                    icon: Icons.explore_outlined,
                    label: context.l10n.openingExplorer,
                    onTap: isOnline ? openExplorer : null,
                  ),
                  (
                    icon: Icons.edit_outlined,
                    label: context.l10n.boardEditor,
                    onTap: () => Navigator.of(context).pushHidingTabBar(
                      BoardEditorScreen.buildRoute((
                        initialVariant: Variant.standard,
                        initialFen: null,
                        initialOrientation: null,
                      )),
                    ),
                  ),
                  (
                    icon: Icons.alarm_outlined,
                    label: context.l10n.clock,
                    onTap: () =>
                        Navigator.of(context).pushHidingTabBar(ClockToolScreen.buildRoute()),
                  ),
                  (
                    icon: Icons.upload_file_outlined,
                    label: context.l10n.importPgn,
                    onTap: () => Navigator.of(context).push(ImportPgnScreen.buildRoute()),
                  ),
                ],
              ),
            ],
          ),
        ),
        ListSection(
          header: const Text('Social'),
          hasLeading: true,
          children: [
            if (authUser != null)
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: Text(context.l10n.friends),
                subtitle: following != null && following.isNotEmpty
                    ? Text(
                        '${following.length} followed · '
                        '${following.where((f) => f.user.isOnline == true).length} online',
                      )
                    : null,
                enabled: isOnline,
                trailing: chevron,
                onTap: () => Navigator.of(context).push(FriendScreen.buildRoute()),
              ),
            ListTile(
              leading: const Icon(Icons.person_search_outlined),
              title: Text(context.l10n.players),
              enabled: isOnline,
              trailing: chevron,
              onTap: () => Navigator.of(context).push(PlayerScreen.buildRoute()),
            ),
          ],
        ),
        ListSection(
          header: const Text('App'),
          hasLeading: true,
          children: [
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(context.l10n.settingsSettings),
              subtitle: const Text('Board, sound, theme, account'),
              trailing: chevron,
              onTap: () => Navigator.of(context).push(SettingsScreen.buildRoute()),
            ),
            ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: const Text('Backup & restore'),
              subtitle: switch (ref.watch(autoBackupsProvider)) {
                AsyncData(:final value) when value.isNotEmpty => Text(
                  'Last backup: ${relativeDate(context.l10n, value.first.date)}',
                ),
                _ => null,
              },
              trailing: chevron,
              onTap: () => Navigator.of(context).push(BackupScreen.buildRoute()),
            ),
          ],
        ),
        Padding(
          padding: Styles.bodySectionPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KnightlyMessage(style: TextTheme.of(context).bodyMedium),
              const SizedBox(height: 4.0),
              // Knightly's version (pubspec.yaml).
              Text(
                'Version ${ref.read(preloadedDataProvider).requireValue.packageInfo.version}',
                style: TextTheme.of(context).bodySmall
                    ?.copyWith(color: ColorScheme.of(context).onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The top of the profile: the user's initial, name, level and title, since when they're on
/// lichess, then their ratings by time control (or, with ratings hidden, their games, hours played
/// and puzzles solved) and lichess's total play time in hours.
class const _ProfileHeader() extends ConsumerWidget {
  static const _perfs = [Perf.bullet, Perf.blitz, Perf.rapid, Perf.classical, Perf.puzzle];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    final level = ref.watch(progressionProvider).value?.level;
    final progression = ref.watch(progressionProvider).value;
    final showRatings = switch (ref.watch(showRatingsPrefProvider)) {
      AsyncData(:final value) => value != ShowRatings.no,
      _ => false,
    };
    if (account == null) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final hours = account.playTime?.total.inHours;
    final games = account.count?.all;
    final number = NumberFormat.decimalPattern();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 0.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AccountAvatar(account, radius: 26),
              const SizedBox(width: 14.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      account.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 26,
                        height: 1.1,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (level != null)
                      Text(
                        'Level ${level.number} · ${level.title}',
                        style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
                      ),
                    if (account.createdAt case final createdAt?)
                      Text(
                        'lichess.org · member since ${DateFormat.yMMMM().format(createdAt)}',
                        style: muted,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16.0),
          StatStrip(
            stats: showRatings
                ? [
                    for (final perf in _perfs)
                      if (account.perfs[perf] case final userPerf?)
                        (
                          value: '${userPerf.rating}${userPerf.provisional == true ? '?' : ''}',
                          label: perf.shortTitle,
                        ),
                  ]
                // Ratings hidden: the games, the hours played, the puzzles solved.
                : [
                    if (games != null) (value: number.format(games), label: 'games played'),
                    if (hours != null) (value: number.format(hours), label: 'h played'),
                    if (progression != null)
                      (value: number.format(progression.puzzlesSolved), label: 'puzzles solved'),
                  ],
          ),
          if (showRatings && (hours != null || games != null))
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                [
                  if (hours != null) '${number.format(hours)} h played',
                  if (games != null) '${number.format(games)} games',
                ].join(' · '),
                style: muted,
              ),
            ),
        ],
      ),
    );
  }
}

typedef _Tool = ({IconData icon, String label, VoidCallback? onTap});

/// The tools, three to a row, in cells ruled by hairlines.
class const _ToolGrid({required final List<_Tool> tools}) extends StatelessWidget {
  static const _columns = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final rows = [
      for (var i = 0; i < tools.length; i += _columns)
        tools.sublist(i, (i + _columns).clamp(0, tools.length)),
    ];
    return Container(
      color: scheme.outlineVariant,
      padding: const EdgeInsets.all(1.0),
      child: Column(
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const SizedBox(height: 1.0),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var column = 0; column < _columns; column++) ...[
                    if (column > 0) const SizedBox(width: 1.0),
                    Expanded(
                      child: column < row.length
                          ? Material(
                              color: scheme.surface,
                              child: InkWell(
                                onTap: row[column].onTap,
                                child: Opacity(
                                  opacity: row[column].onTap != null ? 1.0 : 0.4,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(12.0, 14.0, 8.0, 12.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Icon(row[column].icon, size: 22, color: scheme.onSurface),
                                        const SizedBox(height: 10.0),
                                        Text(
                                          row[column].label,
                                          maxLines: 2,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          // An empty cell rather than filler.
                          : ColoredBox(color: scheme.surface),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
