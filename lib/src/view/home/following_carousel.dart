import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/relation/following_user.dart';
import 'package:lichess_mobile/src/model/relation/relation_repository.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/string.dart';
import 'package:lichess_mobile/src/view/relation/friend_screen.dart';
import 'package:lichess_mobile/src/view/user/user_or_profile_screen.dart';
import 'package:lichess_mobile/src/view/user/user_screen.dart';
import 'package:lichess_mobile/src/view/watch/tv_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/shimmer.dart';
import 'package:lichess_mobile/src/widgets/user.dart';
import 'package:material_ui/material_ui.dart';

final followingCarouselProvider = FutureProvider.autoDispose<IList<FollowingUser>>((ref) {
  final authUser = ref.watch(authControllerProvider);
  if (authUser == null) {
    return Future.value(const IListConst<FollowingUser>([]));
  }
  return ref.watch(relationRepositoryProvider).getRecentFollowing();
}, name: 'FollowingCarouselProvider');

/// The friends (users followed): the ones playing, then online, then the others, as rows.
class const FollowingCarousel(final AsyncValue<IList<FollowingUser>> followingAsync, {super.key})
    extends ConsumerStatefulWidget {
  @override
  ConsumerState<FollowingCarousel> createState() => _FollowingWidgetState();
}

class _FollowingWidgetState() extends ConsumerState<FollowingCarousel> {
  static const _maxFriendsToShow = 5;

  @override
  Widget build(BuildContext context) {
    return widget.followingAsync.when(
      loading: () => Shimmer(
        child: ShimmerLoading(
          isLoading: true,
          child: ListSection.loading(itemsNumber: 2, header: true),
        ),
      ),
      error: (e, s) => const SizedBox.shrink(),
      data: (users) {
        if (users.isEmpty) {
          return const SizedBox.shrink();
        }
        // Playing first, then online, then the others.
        int rank(FollowingUser friend) => friend.playing == true
            ? 0
            : friend.user.isOnline == true
            ? 1
            : 2;
        final sorted = users.sortOrdered((a, b) => rank(a).compareTo(rank(b)));
        final online = users.where((friend) => rank(friend) < 2).length;
        final scheme = ColorScheme.of(context);

        return ListSection(
          header: const Text('Friends online'),
          headerTrailing: Text('$online of ${users.length}'),
          onHeaderTap: users.length > _maxFriendsToShow
              ? () => Navigator.of(context).push(FriendScreen.buildRoute())
              : null,
          children: [
            for (final friend in sorted.take(_maxFriendsToShow))
              ListTile(
                onTap: () =>
                    Navigator.of(context).push(UserOrProfileScreen.buildRoute(friend.user)),
                // The initial in a circle, with a cobalt dot when online.
                leading: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.outline),
                      ),
                      child: Text(
                        friend.user.name.characters.first.toUpperCase(),
                        style: const TextStyle(fontFamily: Mono.serif, fontSize: 17),
                      ),
                    ),
                    if (friend.user.isOnline == true)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: scheme.primary,
                            border: Border.all(color: scheme.surface, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
                title: UserFullNameWidget(
                  user: friend.user,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  friend.playing == true
                      ? context.l10n.playingRightNow
                      : friend.user.isOnline == true
                      ? context.l10n.online.capitalize()
                      : friend.seenAt != null
                      ? context.l10n.lastSeenActive(relativeDate(context.l10n, friend.seenAt!))
                      : context.l10n.offline.capitalize(),
                ),
                trailing: friend.playing == true
                    ? TextButton(
                        onPressed: () =>
                            Navigator.of(context)
                                .pushHidingTabBar(TvScreen.buildRoute(user: friend.user)),
                        child: const Text('Watch'),
                      )
                    : TextButton(
                        onPressed: () =>
                            UserScreen.challengeUser(friend.user, context: context, ref: ref),
                        child: const Text('Challenge'),
                      ),
              ),
          ],
        );
      },
    );
  }
}
