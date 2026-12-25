import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/experimental/mutation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/account/home_preferences.dart';
import 'package:lichess_mobile/src/model/account/home_widgets.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/account/ongoing_games_notifier.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_repository.dart';
import 'package:lichess_mobile/src/model/challenge/challenges.dart';
import 'package:lichess_mobile/src/model/correspondence/correspondence_game_storage.dart';
import 'package:lichess_mobile/src/model/correspondence/offline_correspondence_game.dart';
import 'package:lichess_mobile/src/model/game/game_history.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/relation/following_user.dart';
import 'package:lichess_mobile/src/model/review/auto_tag_run.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/lichess_icons.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/focus_detector.dart';
import 'package:lichess_mobile/src/utils/image.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/utils/screen.dart';
import 'package:lichess_mobile/src/view/account/account_menu.dart';
import 'package:lichess_mobile/src/view/account/profile_screen.dart';
import 'package:lichess_mobile/src/view/auth/sign_in_error.dart';
import 'package:lichess_mobile/src/view/auth/sign_in_options.dart';
import 'package:lichess_mobile/src/view/blog/blog_screen.dart';
import 'package:lichess_mobile/src/view/book/books_home_section.dart';
import 'package:lichess_mobile/src/view/correspondence/offline_correspondence_game_screen.dart';
import 'package:lichess_mobile/src/view/game/offline_correspondence_games_screen.dart';
import 'package:lichess_mobile/src/view/home/blog_carousel.dart';
import 'package:lichess_mobile/src/view/home/daily_training_card.dart';
import 'package:lichess_mobile/src/view/home/following_carousel.dart';
import 'package:lichess_mobile/src/view/home/today_card.dart';
import 'package:lichess_mobile/src/view/play/ongoing_games_screen.dart';
import 'package:lichess_mobile/src/view/play/play_menu.dart';
import 'package:lichess_mobile/src/view/play/quick_game_matrix.dart';
import 'package:lichess_mobile/src/view/progress/celebration_dialog.dart';
import 'package:lichess_mobile/src/view/progress/monthly_report_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_tab_screen.dart' show DailyPuzzle;
import 'package:lichess_mobile/src/view/review/weekly_review_screen.dart';
import 'package:lichess_mobile/src/view/study/study_bookmarks_view.dart';
import 'package:lichess_mobile/src/view/user/challenge_requests_screen.dart';
import 'package:lichess_mobile/src/view/user/recent_games.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/haptic_refresh_indicator.dart';
import 'package:lichess_mobile/src/widgets/knightly_message.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/server_outage_display.dart';
import 'package:lichess_mobile/src/widgets/shimmer.dart';
import 'package:material_ui/material_ui.dart';

/// Number of cold app starts before hiding the home customization tip.
const kColdAppStartsHideCustomizationTipThreshold = 5;

class const HomeTabScreen({super.key, final bool editModeEnabled = false})
    extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({bool editModeEnabled = false}) {
    return buildScreenRoute(
      screen: HomeTabScreen(editModeEnabled: editModeEnabled),
      // Editing the home widgets is a full screen task, closed with its OK button.
      fullscreenDialog: editModeEnabled,
    );
  }

  @override
  ConsumerState<HomeTabScreen> createState() => _HomeScreenState();
}

const String kHideHomeWidgetCustomizationTip = 'app_hide_home_widget_customization_tip';

class _HomeScreenState() extends ConsumerState<HomeTabScreen> {
  ImageColorWorker? _worker;
  final _refreshKey = GlobalKey<RefreshIndicatorState>();

  DateTime? _focusLostAt;

  bool wasOnline = true;
  bool hasRefreshed = false;

  /// Whether level-ups and achievements are being celebrated, so that they are shown only once.
  bool _isCelebrating = false;

  /// Starts Knightly's tagging of the user's new games, a moment after Home shows.
  Timer? _autoTagTimer;

  @override
  void initState() {
    super.initState();
    _loadImageWorker();
    // Knightly tags the user's new games when they let it (it does nothing otherwise).
    _autoTagTimer = Timer(const Duration(seconds: 10), () {
      // Not while an Auto-tag games run is going on: one engine job at a time.
      if (mounted && !(ref.read(autoTagRunProvider)?.isRunning ?? false)) {
        ref.read(autoTaggingProvider).tagRecentGames();
      }
    });
  }

  @override
  void dispose() {
    _autoTagTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadImageWorker() async {
    final worker = await ref.read(imageWorkerFactoryProvider).spawn();
    if (mounted) {
      setState(() {
        _worker = worker;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Knightly: celebrates the level-ups and achievements, wherever the user is (the Home tab is
    // always built).
    ref.listen(progressionProvider, (_, next) {
      final celebrations = next.value?.celebrations;
      if (celebrations == null || celebrations.isEmpty || _isCelebrating) return;
      _isCelebrating = true;
      showCelebrations(context, celebrations).whenComplete(() async {
        await ref.read(progressionProvider.notifier).markCelebrated();
        _isCelebrating = false;
      });
    });
    ref.listen(connectivityChangesProvider, (_, connectivity) {
      // Refresh the data only once if it was offline and is now online
      if (!connectivity.isRefreshing && connectivity.hasValue) {
        final isNowOnline = connectivity.value!.isOnline;

        if (!hasRefreshed && !wasOnline && isNowOnline) {
          hasRefreshed = true;
          _refreshData(isOnline: isNowOnline);
        }

        wasOnline = isNowOnline;
      }
    });

    // Watched directly rather than through [isDeviceOnlineProvider], because
    // this screen shows a spinner until the connectivity status is known.
    return ref
        .watch(connectivityChangesProvider)
        .when(
          skipLoadingOnReload: true,
          data: (connectivity) {
            final isOnline = connectivity.isOnline;
            final authUser = ref.watch(authControllerProvider);
            final ongoingGames = ref.watch(ongoingGamesProvider);
            final offlineCorresGames = ref.watch(offlineOngoingCorrespondenceGamesProvider);
            final recentGames = ref.watch(myRecentGamesProvider);
            final nbOfGames = ref.watch(userNumberOfGamesProvider(null)).value ?? 0;
            final isTablet = isTabletOrLarger(context);

            // Everything the lichess server provides is unavailable both when the
            // device is offline and when the server itself is down. Widgets backed
            // by local data (recent games, offline correspondence games) keep
            // working in either case, so only the server-backed ones are hidden,
            // and a [ServerOutageDisplay] is shown in their place during an outage.
            final isServerUnavailable = ref
                .watch(lichessConnectionStatusProvider)
                .isServerUnavailable;
            final hasServerContent = isOnline && !isServerUnavailable;
            final showOutage = isServerUnavailable && !widget.editModeEnabled;

            final blogPosts = hasServerContent
                ? ref.watch(blogCarouselProvider)
                : const AsyncValue.data(IListConst<BlogPost>([]));
            final followingAsync = authUser != null && hasServerContent
                ? ref.watch(followingCarouselProvider)
                : const AsyncValue.data(IListConst<FollowingUser>([]));

            // Widgets whose content can be empty should not show a checkbox in
            // edit mode when there is nothing to display next to it.
            final hasFollowing = followingAsync.maybeWhen(
              data: (following) => following.isNotEmpty,
              orElse: () => true,
            );

            final isKidMode = ref.watch(kidModeProvider).value ?? false;

            // Show the welcome screen if not logged in and there are no recent games and no stored games
            // (i.e. first installation, or the user has never played a game)
            final shouldShowWelcomeScreen =
                authUser == null &&
                recentGames.maybeWhen(data: (data) => data.isEmpty, orElse: () => false);

            List<Widget> widgets;

            if (shouldShowWelcomeScreen) {
              final welcomeWidgets = [
                if (showOutage) const ServerOutageDisplay(),
                if (!widget.editModeEnabled) ...[
                  Padding(
                    padding: Styles.bodySectionPadding,
                    child: KnightlyMessage(style: TextTheme.of(context).bodyLarge),
                  ),
                  const SizedBox(height: 8.0),
                  if (authUser == null) ...[
                    const Center(child: _SignInWidget()),
                    const SizedBox(height: 16.0),
                  ],
                  const _HomeCustomizationTip(),
                ],
              ];

              widgets = [
                if (isTablet)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...welcomeWidgets,
                            const SizedBox(height: 32.0),
                            const _TabletCreateAGameSection(),
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  ...welcomeWidgets,
                  if (hasServerContent)
                    const _EditableWidget(
                      widget: HomeEditableWidget.quickPairing,
                      shouldShow: true,
                      child: Padding(padding: Styles.bodySectionPadding, child: QuickGameMatrix()),
                    ),
                  if (_worker != null && !isKidMode)
                    _EditableWidget(
                      widget: HomeEditableWidget.blogCarousel,
                      shouldShow: hasServerContent,
                      child: _BlogCarouselWidget(blogPosts, _worker!),
                    ),
                ],
              ];
            } else if (isTablet) {
              widgets = [
                if (!widget.editModeEnabled) ...[const _HomeCustomizationTip()],
                if (showOutage) const ServerOutageDisplay(),
                if (authUser != null && !widget.editModeEnabled)
                  Padding(
                    padding: Styles.bodySectionPadding,
                    child: TodayCard(recentGames: recentGames),
                  ),
                if (authUser != null && !widget.editModeEnabled)
                  const Padding(padding: Styles.bodySectionPadding, child: DailyTrainingCard()),
                // Knightly: lichess's puzzle of the day, on Home.
                if (!widget.editModeEnabled)
                  const Padding(padding: Styles.bodySectionPadding, child: DailyPuzzle()),
                if (hasServerContent)
                  _EditableWidget(
                    widget: HomeEditableWidget.friends,
                    shouldShow: authUser != null && hasServerContent && hasFollowing,
                    child: FollowingCarousel(followingAsync),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Column(
                        children: [
                          const SizedBox(height: 8.0),
                          const _TabletCreateAGameSection(),
                          if (hasServerContent)
                            _OngoingGamesPreview(ongoingGames, maxGamesToShow: 5)
                          else
                            _OfflineCorrespondencePreview(offlineCorresGames, maxGamesToShow: 5),
                        ],
                      ),
                    ),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.max,
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8.0),
                          if (_worker != null && !isKidMode)
                            _EditableWidget(
                              widget: HomeEditableWidget.blogCarousel,
                              shouldShow: hasServerContent,
                              child: _BlogCarouselWidget(blogPosts, _worker!),
                            ),
                          RecentGamesWidget(
                            recentGames: recentGames,
                            nbOfGames: nbOfGames,
                            user: null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ];
            } else {
              final hasOngoingGames =
                  (hasServerContent &&
                      ongoingGames.maybeWhen(
                        data: (data) => data.isNotEmpty,
                        orElse: () => false,
                      )) ||
                  (!hasServerContent &&
                      offlineCorresGames.maybeWhen(
                        data: (data) => data.isNotEmpty,
                        orElse: () => false,
                      ));
              // Knightly's dashboard: the widgets in the user's order (customize mode).
              final homePrefs = ref.watch(homePreferencesProvider);
              widgets = [
                const _HomeCustomizationTip(),
                if (showOutage) const ServerOutageDisplay(),
                // A month's report ready: until it's opened or dismissed.
                if (authUser != null) const MonthlyReportNotice(),
                // The weekly review ready: until it's done or dismissed.
                if (authUser != null) const WeeklyReviewNotice(),
                for (final homeWidget in homePrefs.orderedWidgets)
                  if (homePrefs.isShown(homeWidget))
                    ?switch (homeWidget) {
                      .today when authUser != null => Padding(
                        padding: Styles.bodySectionPadding,
                        child: TodayCard(recentGames: recentGames),
                      ),
                      .dailyTraining when authUser != null => const Padding(
                        padding: Styles.bodySectionPadding,
                        child: DailyTrainingCard(),
                      ),
                      .quickPairing when hasServerContent => const Padding(
                        padding: Styles.bodySectionPadding,
                        child: QuickGameMatrix(),
                      ),
                      .dailyPuzzle => const Padding(
                        padding: Styles.bodySectionPadding,
                        child: DailyPuzzle(),
                      ),
                      .ongoingGames when hasOngoingGames =>
                        hasServerContent
                            ? _OngoingGamesList(ongoingGames)
                            : _OfflineCorrespondenceList(offlineCorresGames),
                      .bookmarkedStudies => const BookmarkedStudiesSection(),
                      .books => const BooksHomeSection(),
                      .friends when authUser != null && hasServerContent && hasFollowing =>
                        FollowingCarousel(followingAsync),
                      .recentGames => RecentGamesWidget(
                        recentGames: recentGames,
                        nbOfGames: nbOfGames,
                        user: null,
                      ),
                      .blogCarousel when _worker != null && !isKidMode && hasServerContent =>
                        _BlogCarouselWidget(blogPosts, _worker!),
                      _ => null,
                    },
              ];
            }

            final content = ListView(
              controller: homeScrollController,
              children: [
                if (Theme.of(context).platform != TargetPlatform.iOS)
                  _HomeHeadline(authUser?.user, isOnline: isOnline),
                ...widgets,
              ],
            );

            return FocusDetector(
              onFocusLost: () {
                _focusLostAt = DateTime.now();
              },
              onFocusRegained: () {
                if (context.mounted && _focusLostAt != null) {
                  final duration = DateTime.now().difference(_focusLostAt!);
                  if (duration.inSeconds < 10) {
                    return;
                  }
                  _refreshData(isOnline: isOnline);
                }
              },
              child: PlatformScaffold(
                appBar: widget.editModeEnabled
                    ? PlatformAppBar(
                        title: const Text('Customize Home'),
                        leading: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(context.l10n.ok),
                        ),
                        leadingWidth: 80.0,
                        automaticallyImplyLeading: false,
                      )
                    : PlatformAppBar(
                        // Android (Minimal Mono): the wordmark, the greeting being the page's
                        // headline. iOS: the greeting, without a name when logged out.
                        title: Theme.of(context).platform == TargetPlatform.iOS
                            ? _GreetingWidget(authUser?.user, isOnline: isOnline)
                            : const Text(
                                'Knightly',
                                style: TextStyle(
                                  fontFamily: Mono.serif,
                                  fontStyle: FontStyle.italic,
                                  fontSize: 22,
                                ),
                              ),
                        centerTitle: false,
                        actions: [
                          const _ChallengeScreenButton(),
                          // Customize mode: the order of the widgets and which are shown.
                          SemanticIconButton(
                            icon: const Icon(Icons.edit_outlined),
                            semanticsLabel: 'Customize Home',
                            onPressed: () => Navigator.of(
                              context,
                              rootNavigator: true,
                            ).push(HomeTabScreen.buildRoute(editModeEnabled: true)),
                          ),
                          const AccountMenuButton(),
                        ],
                      ),
                body: widget.editModeEnabled
                    ? const _CustomizeHome()
                    : HapticRefreshIndicator(
                        key: _refreshKey,
                        // Not gated on the connectivity status: the device may be marked
                        // offline while its network is back, and the responses to these
                        // requests are what tell the connectivity check to run again.
                        onRefresh: () => _refreshData(isOnline: true),
                        child: content,
                      ),
              ),
            );
          },
          error: (_, _) => const CenterLoadingIndicator(),
          loading: () => const CenterLoadingIndicator(),
        );
  }

  Future<void> _refreshData({required bool isOnline}) async {
    try {
      await Future.wait([
        ref.refresh(myRecentGamesProvider.future),
        if (isOnline) ref.refresh(challengesProvider.future),
        if (isOnline) ref.refresh(accountProvider.future),
        if (isOnline) ref.refresh(ongoingGamesProvider.future),
        if (isOnline) ref.refresh(followingCarouselProvider.future),
        if (isOnline) ref.read(progressionProvider.notifier).refresh(),
      ]);
    } catch (_) {
      // Refreshing while the server is unavailable is expected to fail. Each
      // provider surfaces its own error, and the failed responses are what keep
      // the server status up to date, so there is nothing to do here.
    }
  }
}

class const _SignInWidget() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signInState = ref.watch(signInMutation);

    ref.listen(signInMutation, (_, next) => showSignInErrorSnackBar(context, next));

    return FilledButton(
      onPressed: switch (signInState) {
        MutationPending() => null,
        _ => () => showSignInOptions(context, ref),
      },
      child: Text(context.l10n.signIn),
    );
  }
}

/// A widget of Home shown unless the user switched it off (customize mode).
///
/// [shouldShow] is false when there's nothing to show (e.g. the quick pairing matrix while
/// offline).
class const _EditableWidget({
  required final Widget child,
  required final HomeEditableWidget widget,
  required final bool shouldShow,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isShown = ref.watch(homePreferencesProvider).isShown(widget);
    return shouldShow && isShown ? child : const SizedBox.shrink();
  }
}

/// Customize mode: the widgets of Home, dragged by their handle to reorder them and switched off
/// to hide them (they then move to the Hidden group).
class const _CustomizeHome() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final homePrefs = ref.watch(homePreferencesProvider);
    final notifier = ref.read(homePreferencesProvider.notifier);
    final shown = homePrefs.orderedWidgets.where(homePrefs.isShown).toIList();
    final hidden = homePrefs.orderedWidgets.where((w) => !homePrefs.isShown(w)).toIList();
    final muted = TextStyle(color: ColorScheme.of(context).onSurfaceVariant);

    return ListView(
      key: const ValueKey('customize-home'),
      padding: const EdgeInsets.only(bottom: 32.0),
      children: [
        Padding(
          padding: Styles.bodySectionPadding,
          child: Text(
            "Drag to reorder. Switch off what you don't use; you can turn it back on here at any "
            'time.',
            style: muted,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 0.0),
          child: ListSectionHeader(title: Text('Shown on Home · ${shown.length}')),
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (oldIndex, newIndex) => notifier.reorder(shown, oldIndex, newIndex),
          children: [
            for (final (index, homeWidget) in shown.indexed)
              ListTile(
                key: ValueKey(homeWidget),
                leading: ReorderableDragStartListener(
                  index: index,
                  child: const Icon(Icons.drag_handle),
                ),
                title: Text(homeWidget.label(context.l10n)),
                subtitle: Text(homeWidget.description),
                trailing: _CustomizeRowTrailing(homeWidget),
              ),
          ],
        ),
        if (hidden.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
            child: ListSectionHeader(title: Text('Hidden · ${hidden.length}')),
          ),
          for (final homeWidget in hidden)
            ListTile(
              key: ValueKey(homeWidget),
              leading: const Icon(Icons.visibility_off_outlined),
              title: Text(homeWidget.label(context.l10n)),
              subtitle: Text(homeWidget.description),
              trailing: _CustomizeRowTrailing(homeWidget),
            ),
        ],
        Padding(
          padding: Styles.bodySectionPadding,
          child: TextButton(
            onPressed: notifier.resetOrder,
            child: const Text('Reset to the default order'),
          ),
        ),
      ],
    );
  }
}

/// The switch of a widget in customize mode ("Always" if it can't be hidden), with the time
/// controls button for the quick pairing.
class const _CustomizeRowTrailing(final HomeEditableWidget homeWidget) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isShown = ref.watch(homePreferencesProvider.select((p) => p.isShown(homeWidget)));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (homeWidget == HomeEditableWidget.quickPairing)
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Time controls',
            onPressed: () => showTimeControlPicker(context, ref),
          ),
        if (homeWidget.alwaysEnabled)
          Text('Always', style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant))
        else
          Switch.adaptive(
            key: ValueKey('switch-${homeWidget.name}'),
            value: isShown,
            onChanged: (_) => ref.read(homePreferencesProvider.notifier).toggleWidget(homeWidget),
          ),
      ],
    );
  }
}

class _IsDayTimeNotifier() extends Notifier<bool> {
  Timer? _timer;

  @override
  bool build() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      ref.invalidateSelf();
    });

    ref.onDispose(() {
      _timer?.cancel();
    });

    final hour = DateTime.now().hour;
    return hour >= 6 && hour < 18; // Daytime is between 6 AM and 6 PM
  }
}

final _isDayTimeProvider = NotifierProvider.autoDispose<_IsDayTimeNotifier, bool>(
  _IsDayTimeNotifier.new,
  name: '_isDayTimeProvider',
);

/// The greeting of the user, as the app bar title, which opens the profile when logged in.
/// The greeting of the home app bar, with an "Offline" subtitle while the device is offline.
class const _GreetingWidget(
  /// Null when logged out: the greeting has no name.
  final LightUser? user, {
  required final bool isOnline,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDayTime = ref.watch(_isDayTimeProvider);
    final user = this.user;
    final text = user != null
        ? (isDayTime ? context.l10n.mobileGoodDay : context.l10n.mobileGoodEvening)(user.name)
        : isDayTime
        ? context.l10n.mobileGoodDayWithoutName
        : context.l10n.mobileGoodEveningWithoutName;
    final greeting = '${isDayTime ? '☀️' : '🌙'} $text';

    void openProfile() {
      Navigator.of(context).push(ProfileScreen.buildRoute());
    }

    return InkWell(
      onTap: user != null ? openProfile : null,
      borderRadius: const BorderRadius.all(Radius.circular(8.0)),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          Text(
            greeting,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // On iOS, smaller than the large title of the other tabs, so that the greeting fits.
            style: Theme.of(context).platform == TargetPlatform.iOS
                ? TextTheme.of(context).titleLarge
                : null,
          ),
          if (!isOnline)
            Text(
              context.l10n.noNetwork,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextTheme.of(context).bodySmall
                  ?.copyWith(color: textShade(context, Styles.subtitleOpacity)),
            ),
        ],
      ),
    );
  }
}

/// The top of Home on Android: the date, and the greeting in the serif ("Good evening."), with
/// "No network" while offline. Opens the profile when logged in.
class const _HomeHeadline(final LightUser? user, {required final bool isOnline})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDayTime = ref.watch(_isDayTimeProvider);
    final scheme = ColorScheme.of(context);
    final user = this.user;
    final greeting = user != null
        ? (isDayTime ? context.l10n.mobileGoodDay : context.l10n.mobileGoodEvening)(user.name)
        : isDayTime
        ? context.l10n.mobileGoodDayWithoutName
        : context.l10n.mobileGoodEveningWithoutName;
    return InkWell(
      onTap: user != null ? () => Navigator.of(context).push(ProfileScreen.buildRoute()) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 0.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'TODAY · ${DateFormat('EEEE d MMMM').format(DateTime.now()).toUpperCase()}',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(height: 6.0),
            Text(
              '$greeting.',
              style: TextStyle(
                fontFamily: Mono.serif,
                fontSize: 32,
                height: 1.1,
                letterSpacing: -0.3,
                color: scheme.onSurface,
              ),
            ),
            if (!isOnline)
              Padding(
                padding: const EdgeInsets.only(top: 4.0),
                child: Text(
                  context.l10n.noNetwork,
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class const _TabletCreateAGameSection() extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _EditableWidget(
          widget: HomeEditableWidget.quickPairing,
          shouldShow: true,
          child: Padding(padding: Styles.bodySectionPadding, child: QuickGameMatrix()),
        ),
        PlayMenu(),
      ],
    );
  }
}

class const _BlogCarouselWidget(
  final AsyncValue<IList<BlogPost>> posts,
  final ImageColorWorker worker,
) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: Styles.verticalBodyPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: Styles.horizontalBodyPadding,
            child: ListSectionHeader(
              title: Text(context.l10n.blog),
              onTap: () => Navigator.of(context).push(BlogScreen.buildRoute()),
            ),
          ),
          switch (posts) {
            AsyncData(:final value) => BlogCarousel(posts: value, worker: worker),
            AsyncError() => const Padding(
              padding: Styles.bodySectionPadding,
              child: Text('Could not load blog posts.'),
            ),
            _ => Shimmer(
              child: ShimmerLoading(isLoading: true, child: BlogCarousel.loading(worker: worker)),
            ),
          },
        ],
      ),
    );
  }
}

/// The ongoing games, as rows: the live ones, then correspondence (your turn first).
class const _OngoingGamesList(final AsyncValue<IList<OngoingGame>> games) extends StatelessWidget {
  static const _maxGamesToShow = 5;

  @override
  Widget build(BuildContext context) {
    final value = games.value;
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    final list = [
      ...value.where((game) => game.isRealTime),
      ...value.where((game) => !game.isRealTime && game.isMyTurn),
      ...value.where((game) => !game.isRealTime && !game.isMyTurn),
    ];
    return ListSection(
      header: const Text('Ongoing games'),
      headerTrailing: Text(context.l10n.nbGamesInPlay(list.length)),
      onHeaderTap: list.length > _maxGamesToShow
          ? () => Navigator.of(context).push(OngoingGamesScreen.buildRoute())
          : null,
      children: [for (final game in list.take(_maxGamesToShow)) OngoingGameRow(game: game)],
    );
  }
}

/// The correspondence games saved on the phone, as rows (offline).
class const _OfflineCorrespondenceList(
  final AsyncValue<IList<(DateTime, OfflineCorrespondenceGame)>> offlineCorresGames,
) extends StatelessWidget {
  static const _maxGamesToShow = 5;

  @override
  Widget build(BuildContext context) {
    final data = offlineCorresGames.value;
    if (data == null || data.isEmpty) return const SizedBox.shrink();
    return ListSection(
      header: const Text('Ongoing games'),
      headerTrailing: Text(context.l10n.nbGamesInPlay(data.length)),
      onHeaderTap: data.length > _maxGamesToShow
          ? () => Navigator.of(context).push(OfflineCorrespondenceGamesScreen.buildRoute())
          : null,
      children: [
        for (final (lastModified, game) in data.take(_maxGamesToShow))
          OngoingGameRow(
            game: OngoingGame(
              id: game.id,
              fullId: game.fullId,
              orientation: game.orientation,
              fen: game.lastPosition.fen,
              perf: game.perf,
              speed: game.speed,
              variant: game.variant,
              opponent: game.opponent!.user,
              isMyTurn: game.isMyTurn,
              opponentRating: game.opponent!.rating,
              opponentAiLevel: game.opponent!.aiLevel,
              lastMove: game.lastMove,
              secondsLeft: game.myTimeLeft(lastModified)?.inSeconds,
            ),
            onTap: () => Navigator.of(context).pushHidingTabBar(
              OfflineCorrespondenceGameScreen.buildRoute(initialGame: (lastModified, game)),
            ),
          ),
      ],
    );
  }
}

class const _OngoingGamesPreview(
  final AsyncValue<IList<OngoingGame>> games, {
  required final int maxGamesToShow,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (games) {
      case AsyncData(:final value):
        if (value.isEmpty) {
          return const SizedBox.shrink();
        }
        final realTime = value.where((game) => game.isRealTime);
        final correspondence = value.where((game) => !game.isRealTime);
        final list = [...realTime, ...correspondence].lock;

        return PreviewGameList(
          list: list,
          maxGamesToShow: maxGamesToShow,
          builder: (el) =>
              OngoingGamePreview(game: el, padding: const EdgeInsets.symmetric(vertical: 8.0)),
          moreScreenRouteBuilder: (context) => OngoingGamesScreen.buildRoute(),
        );
      case _:
        return const SizedBox.shrink();
    }
  }
}

class const _OfflineCorrespondencePreview(
  final AsyncValue<IList<(DateTime, OfflineCorrespondenceGame)>> offlineCorresGames, {
  required final int maxGamesToShow,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return offlineCorresGames.maybeWhen(
      data: (data) {
        return PreviewGameList(
          list: data,
          maxGamesToShow: maxGamesToShow,
          builder: (el) => OfflineCorrespondenceGamePreview(game: el.$2, lastModified: el.$1),
          moreScreenRouteBuilder: (context) => OfflineCorrespondenceGamesScreen.buildRoute(),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class const PreviewGameList<T>({
  required final IList<T> list,
  required final Widget Function(T data) builder,
  required final Route<dynamic> Function(BuildContext) moreScreenRouteBuilder,
  required final int maxGamesToShow,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    if (list.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: Styles.horizontalBodyPadding.add(Styles.sectionTopPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListSectionHeader(
            title: Text(context.l10n.nbGamesInPlay(list.length)),
            onTap: list.length > maxGamesToShow
                ? () {
                    Navigator.of(context).push(moreScreenRouteBuilder(context));
                  }
                : null,
          ),
          for (final data in list.take(maxGamesToShow)) builder(data),
        ],
      ),
    );
  }
}

class const _ChallengeScreenButton() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authUser = ref.watch(authControllerProvider);
    if (authUser == null) {
      return const SizedBox.shrink();
    }
    // The home tab shows the outage message, so it is clear why this is
    // disabled when the server is down.
    final connectionStatus = ref.watch(lichessConnectionStatusProvider);
    final challenges = ref.watch(challengesProvider);

    final inwardCount = challenges.value?.inward.length ?? 0;
    final outwardCount = challenges.value?.outward.length ?? 0;

    if (inwardCount == 0 && outwardCount == 0) {
      return const SizedBox.shrink();
    }

    return SemanticIconButton(
      icon: Badge.count(
        count: inwardCount,
        isLabelVisible: inwardCount > 0,
        child: const Icon(LichessIcons.crossed_swords, size: 18.0),
      ),
      semanticsLabel: context.l10n.preferencesNotifyChallenge,
      onPressed: connectionStatus != LichessConnectionStatus.online
          ? null
          : () {
              ref.invalidate(challengesProvider);
              Navigator.of(context).push(ChallengeRequestsScreen.buildRoute());
            },
    );
  }
}

class const _TipCard({required final Widget content, required final List<Widget> actions})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: Styles.bodyPadding,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(8.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.bodyLarge,
                child: Padding(padding: const EdgeInsets.all(8.0), child: content),
              ),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

class const _HomeCustomizationTip() extends StatefulWidget {
  @override
  State<_HomeCustomizationTip> createState() => _HomeCustomizationTipState();
}

class _HomeCustomizationTipState() extends State<_HomeCustomizationTip> {
  bool _shouldDisplayHomeWidgetCustomizationTip() {
    final prefs = LichessBinding.instance.sharedPreferences;

    return prefs.getBool(kHideHomeWidgetCustomizationTip) != true &&
        LichessBinding.instance.numAppStarts <= kColdAppStartsHideCustomizationTipThreshold;
  }

  void _setHideHomeWidgetCustomizationTip() {
    LichessBinding.instance.sharedPreferences.setBool(kHideHomeWidgetCustomizationTip, true);

    // trigger rebuild to hide the tip
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_shouldDisplayHomeWidgetCustomizationTip()) {
      return const SizedBox.shrink();
    }

    return _TipCard(
      content: Text(context.l10n.mobileCustomizeHomeTip),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(
              context,
              rootNavigator: true,
            ).push(HomeTabScreen.buildRoute(editModeEnabled: true));

            _setHideHomeWidgetCustomizationTip();
          },
          child: Text(context.l10n.mobileCustomizeButton),
        ),
        const SizedBox(width: 8.0),
        TextButton(
          onPressed: () {
            _setHideHomeWidgetCustomizationTip();
          },
          child: Text(context.l10n.mobileCustomizeHomeTipDismiss),
        ),
      ],
    );
  }
}
