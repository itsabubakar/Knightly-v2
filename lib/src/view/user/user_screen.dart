import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoListTileChevron;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/game/game_filter.dart';
import 'package:lichess_mobile/src/model/relation/relation_repository.dart';
import 'package:lichess_mobile/src/model/scouting/scout_controller.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/model/user/user_repository.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/lichess_colors.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/lichess_assets.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/utils/share.dart';
import 'package:lichess_mobile/src/utils/string.dart';
import 'package:lichess_mobile/src/view/message/inbox_in_browser.dart';
import 'package:lichess_mobile/src/view/play/challenge_odd_bots_screen.dart';
import 'package:lichess_mobile/src/view/play/create_challenge_bottom_sheet.dart';
import 'package:lichess_mobile/src/view/user/countries.dart';
import 'package:lichess_mobile/src/view/user/game_history_screen.dart';
import 'package:lichess_mobile/src/view/user/perf_cards.dart';
import 'package:lichess_mobile/src/view/user/recent_games.dart';
import 'package:lichess_mobile/src/view/user/scout_screen.dart';
import 'package:lichess_mobile/src/view/user/user_activity.dart';
import 'package:lichess_mobile/src/view/user/user_profile.dart';
import 'package:lichess_mobile/src/view/user/user_stats_section.dart';
import 'package:lichess_mobile/src/view/watch/tv_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/haptic_refresh_indicator.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/network_image.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:lichess_mobile/src/widgets/user.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

final _userScreenDataProvider = FutureProvider.autoDispose.family<UserScreenData, UserId>(
  (ref, id) => ref.read(userRepositoryProvider).getUserScreenData(id),
  name: 'UserScreenDataProvider',
);

class const UserScreen({required final LightUser user, super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute(LightUser user) {
    return buildScreenRoute(screen: UserScreen(user: user));
  }

  static void challengeUser(
    LightUser user, {
    required BuildContext context,
    required WidgetRef ref,
  }) {
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) {
      showSnackBar(
        context,
        context.l10n.challengeRegisterToSendChallenges,
        type: SnackBarType.error,
      );
      return;
    }
    final isOddBot = oddBots.contains(user.name.toLowerCase());
    if (isOddBot) {
      Navigator.of(context).push(ChallengeOddBotsScreen.buildRoute(user));
    } else {
      showAdaptiveBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        builder: (_) => CreateChallengeBottomSheet(user: user, navigator: Navigator.of(context)),
      );
    }
  }

  @override
  ConsumerState<UserScreen> createState() => _UserScreenState();
}

class _UserScreenState() extends ConsumerState<UserScreen> {
  bool isLoading = false;

  void setIsLoading(bool value) {
    if (mounted) {
      setState(() {
        isLoading = value;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final userScreenData = ref.watch(_userScreenDataProvider(widget.user.id));
    final updatedLightUser = userScreenData.maybeWhen(
      data: (data) => data.user.lightUser.copyWith(isOnline: data.isOnline),
      orElse: () => null,
    );
    final seenAt = userScreenData.maybeWhen(data: (data) => data.user.seenAt, orElse: () => null);
    return PlatformScaffold(
      appBar: PlatformAppBar(
        centerTitle: false, // user name can be long
        titleSpacing: 0,
        title: UserAppBarTitleWidget(
          user: updatedLightUser ?? widget.user,
          isOnline: updatedLightUser?.isOnline == true,
          seenAt: seenAt,
        ),
        actions: [
          if (isLoading) const PlatformAppBarLoadingIndicator(),
          SemanticIconButton(
            icon: const PlatformShareIcon(),
            semanticsLabel: 'Share profile',
            onPressed: () =>
                launchShareDialog(context, ShareParams(uri: lichessUri('/@/${widget.user.name}'))),
          ),
        ],
      ),
      body: userScreenData.when(
        data: (data) => _UserProfileListView(
          data,
          isLoading,
          setIsLoading,
          onRefresh: () => ref.refresh(_userScreenDataProvider(widget.user.id).future),
        ),
        loading: () => const Center(child: CircularProgressIndicator.adaptive()),
        error: (error, _) {
          if (error is ClientException && error.message.contains('404')) {
            return Center(
              child: Text(
                textAlign: TextAlign.center,
                context.l10n.usernameNotFound(widget.user.name),
                style: Styles.bold,
              ),
            );
          }
          return FullScreenRetryRequest(
            onRetry: () => ref.invalidate(_userScreenDataProvider(widget.user.id)),
          );
        },
      ),
    );
  }
}

class const _UserProfileListView(
  final UserScreenData data,
  final bool isLoading,
  final void Function(bool value) setIsLoading, {
  required final RefreshCallback onRefresh,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final UserScreenData(:user, :recentGames, :activity, :isPlayingLive, :crosstable) = data;

    final isOnline = ref.watch(isDeviceOnlineProvider);
    final nbOfGames = user.count?.all ?? 0;
    final authUser = ref.watch(authControllerProvider);
    final kidMode = ref.watch(kidModeProvider);
    final scoutAllowed = ref.watch(scoutAllowedProvider(user.id));
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;
    final chevron = isIOS ? const CupertinoListTileChevron() : null;

    if (user.disabled == true) {
      return Center(child: Text(context.l10n.settingsThisAccountIsClosed, style: Styles.bold));
    }

    Future<void> userAction(Future<void> Function() action) async {
      setIsLoading(true);
      try {
        await action.call().then((_) => ref.invalidate(_userScreenDataProvider(user.id)));
      } finally {
        setIsLoading(false);
      }
    }

    final canFollow = user.followable == true && user.following != true;
    final canUnfollow = user.following == true;

    return HapticRefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        children: [
          _PlayerHeader(user: user, isOnline: data.isOnline == true),
          // Challenge and follow.
          if (authUser != null && (user.canChallenge != null || canFollow || canUnfollow))
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
              child: Row(
                children: [
                  if (user.canChallenge != null)
                    Expanded(
                      child: FilledButton(
                        onPressed: user.canChallenge == true
                            ? () => UserScreen.challengeUser(
                                user.lightUser,
                                context: context,
                                ref: ref,
                              )
                            : () => showSnackBar(
                                context,
                                context.l10n.challengeXDoesNotAcceptChallenges(user.username),
                              ),
                        child: Text(context.l10n.challengeChallengeToPlay),
                      ),
                    ),
                  if (user.canChallenge != null && (canFollow || canUnfollow))
                    const SizedBox(width: 8.0),
                  if (canFollow || canUnfollow)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: isLoading
                            ? null
                            : () async {
                                await userAction(
                                  () => canFollow
                                      ? ref.read(relationRepositoryProvider).follow(user.id)
                                      : ref.read(relationRepositoryProvider).unfollow(user.id),
                                );
                                ref.invalidate(followingProvider);
                              },
                        child: Text(canFollow ? context.l10n.follow : context.l10n.unfollow),
                      ),
                    ),
                ],
              ),
            ),
          // The user against this player.
          if (authUser != null && crosstable != null && crosstable.nbGames > 0)
            _HeadToHead(
              name: user.username,
              nbGames: crosstable.nbGames,
              mine: crosstable.users[authUser.user.id] ?? 0,
              theirs: crosstable.users[user.id] ?? 0,
              onTap: () => Navigator.of(context).push(
                GameHistoryScreen.buildRoute(
                  user: authUser.user,
                  isOnline: isOnline,
                  gameFilter: GameFilterState(opponent: user),
                ),
              ),
            ),
          UserProfileWidget(user: user),
          RecentGamesWidget(
            recentGames: AsyncData(recentGames),
            nbOfGames: nbOfGames,
            user: user.lightUser,
          ),
          ListSection(
            header: Text(context.l10n.more),
            hasLeading: true,
            children: [
              ListTile(
                leading: const Icon(Icons.query_stats),
                title: const Text('Rating history and stats'),
                subtitle: const Text('Per time control, and activity'),
                trailing: chevron,
                onTap: () =>
                    Navigator.of(context)
                        .push(_PlayerStatsScreen.buildRoute(user: user, activity: activity)),
              ),
              // Off while the user has a game on against them (outside help).
              ListTile(
                key: const ValueKey('scout-row'),
                leading: const Icon(Icons.track_changes_outlined),
                title: Text(
                  authUser?.user.id == user.id ? 'Scout yourself' : 'Scout ${user.username}',
                ),
                subtitle: Text(switch (scoutAllowed) {
                  AsyncData(value: true) => 'Openings, how they lose, a game plan',
                  AsyncData(value: false) => "Not while you're playing them",
                  AsyncError() => "Can't check your current games",
                  _ => 'Checking your current games',
                }),
                enabled: scoutAllowed.value == true,
                trailing: chevron,
                onTap: () => openScout(context, user.lightUser),
              ),
              ListTile(
                leading: const Icon(Icons.live_tv_outlined),
                title: Text(isPlayingLive == true ? 'Watch current game' : context.l10n.watch),
                subtitle: isPlayingLive == true ? Text(context.l10n.playingRightNow) : null,
                trailing: chevron,
                onTap: () =>
                    Navigator.of(context)
                        .pushHidingTabBar(TvScreen.buildRoute(user: user.lightUser)),
              ),
              if (authUser != null &&
                  user.blocking != true &&
                  !user.isBot &&
                  kidMode.value == false)
                ListTile(
                  leading: const Icon(Icons.chat_bubble_outline),
                  title: Text(context.l10n.composeMessage),
                  trailing: chevron,
                  // In the browser: lichess's API can't read the messages.
                  onTap: () => openInboxInBrowser(user.id),
                ),
              if (authUser != null) ...[
                if (user.following != true && user.blocking != true)
                  ListTile(
                    leading: const Icon(Icons.block_outlined),
                    title: Text(context.l10n.block),
                    enabled: !isLoading,
                    onTap: () =>
                        userAction(() => ref.read(relationRepositoryProvider).block(user.id)),
                  )
                else if (user.blocking == true)
                  ListTile(
                    leading: const Icon(Icons.block_outlined),
                    title: Text(context.l10n.unblock),
                    enabled: !isLoading,
                    onTap: () =>
                        userAction(() => ref.read(relationRepositoryProvider).unblock(user.id)),
                  ),
                ListTile(
                  leading: const Icon(Icons.report_problem_outlined),
                  title: Text(context.l10n.reportXToModerators(user.username)),
                  onTap: () => launchUrl(
                    lichessUri('/report', {'username': user.id, 'login': authUser.user.id}),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// The top of a player's profile: their initial (a cobalt dot when online), title, name and
/// flair, where they are and since when they're on lichess, their ratings (or, with ratings
/// hidden, their games and hours played) and lichess's total play time in hours.
class const _PlayerHeader({required final User user, required final bool isOnline})
    extends ConsumerWidget {
  static const _perfs = [Perf.bullet, Perf.blitz, Perf.rapid, Perf.classical, Perf.puzzle];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final showRatings = switch (ref.watch(showRatingsPrefProvider)) {
      AsyncData(:final value) => value != ShowRatings.no,
      _ => false,
    };
    final number = NumberFormat.decimalPattern();
    final hours = user.playTime?.total.inHours;
    final games = user.count?.all;
    final location = [
      ?user.profile?.location,
      if (user.profile?.country case final country?) ?countries[country],
    ].join(', ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // The initial in an outlined circle, with a cobalt dot when online.
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.onSurface),
                    ),
                    child: Text(
                      user.username.characters.first.toUpperCase(),
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 24,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (isOnline)
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.primary,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        if (user.title case final title?) ...[
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: title == 'BOT' ? LichessColors.fancy : scheme.primary,
                            ),
                          ),
                          const SizedBox(width: 6.0),
                        ],
                        Flexible(
                          child: Text(
                            user.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: Mono.serif,
                              fontSize: 26,
                              height: 1.1,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (user.flair case final flair?) ...[
                          const SizedBox(width: 6.0),
                          HttpNetworkImageWidget(
                            lichessFlairSrc(flair),
                            width: 20,
                            height: 20,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      [
                        if (isOnline) context.l10n.online.capitalize(),
                        if (location.isNotEmpty) location,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: scheme.onSurface),
                    ),
                    if (user.createdAt case final createdAt?)
                      Text('Member since ${createdAt.year}', style: muted),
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
                      if (user.perfs[perf] case final userPerf?)
                        (
                          value: '${userPerf.rating}${userPerf.provisional == true ? '?' : ''}',
                          label: perf.shortTitle,
                        ),
                  ]
                // Ratings hidden: the games and the hours played.
                : [
                    if (games != null) (value: number.format(games), label: 'games played'),
                    if (hours != null) (value: number.format(hours), label: 'h played'),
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

/// The user against a player, from lichess's crosstable: the score in the serif and a bar split
/// between the user's points (ink) and theirs (hairline). Opens their games together.
class const _HeadToHead({
  required final String name,
  required final int nbGames,
  required final double mine,
  required final double theirs,
  required final VoidCallback onTap,
}) extends StatelessWidget {
  static String _score(double score) {
    final whole = score.truncate();
    final half = score - whole >= 0.5;
    return half ? (whole == 0 ? '½' : '$whole½') : '$whole';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final total = mine + theirs;
    return Padding(
      padding: Styles.bodySectionPadding,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListSectionHeader(
              title: Text('You vs $name'),
              trailing: Text(nbGames == 1 ? '1 game' : '$nbGames games'),
            ),
            const SizedBox(height: 4.0),
            Text(
              '${_score(mine)} – ${_score(theirs)}',
              style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
            ),
            const SizedBox(height: 8.0),
            if (total > 0)
              SizedBox(
                height: 4,
                child: Row(
                  children: [
                    if (mine > 0)
                      Expanded(
                        flex: (mine * 2).round(),
                        child: ColoredBox(color: scheme.onSurface),
                      ),
                    if (theirs > 0)
                      Expanded(
                        flex: (theirs * 2).round(),
                        child: ColoredBox(color: scheme.outlineVariant),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A player's ratings by time control, their stats and their activity.
class const _PlayerStatsScreen({
  required final User user,
  required final IList<UserActivity> activity,
}) extends StatelessWidget {
  static Route<dynamic> buildRoute({required User user, required IList<UserActivity> activity}) {
    return buildScreenRoute(
      screen: _PlayerStatsScreen(user: user, activity: activity),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text(user.username)),
      body: ListView(
        children: [
          PerfCards(user: user, isMe: false),
          UserStatsSection(user: user, isMe: false),
          UserActivityWidget(activity: AsyncData(activity), user: user.lightUser),
        ],
      ),
    );
  }
}
