import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/account/ongoing_games_notifier.dart';
import 'package:lichess_mobile/src/model/game/game_start.dart';
import 'package:lichess_mobile/src/styles/icon_extensions.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/game/game_screen.dart';
import 'package:lichess_mobile/src/view/game/game_screen_providers.dart';
import 'package:lichess_mobile/src/widgets/board_preview.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/user.dart';
import 'package:material_ui/material_ui.dart';

class const OngoingGamesScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() {
    return buildScreenRoute(screen: const OngoingGamesScreen());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ongoingGames = ref.watch(ongoingGamesProvider);
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: ongoingGames.maybeWhen(
          data: (data) => Text(context.l10n.nbGamesInPlay(data.length)),
          orElse: () => const SizedBox.shrink(),
        ),
      ),
      body: const _Body(),
    );
  }
}

class const _Body() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ongoingGames = ref.watch(ongoingGamesProvider);
    return ongoingGames.maybeWhen(
      data: (data) => ListView(
        children: [
          const SizedBox(height: 8.0),
          ...data.map((game) => OngoingGamePreview(game: game)),
        ],
      ),
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class const OngoingGamePreview({
  required final OngoingGame game,
  final EdgeInsetsGeometry? padding,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Knightly: how long a correspondence game has run ("day 23").
    final startedAt = game.isRealTime ? null : ref.watch(gameStartProvider(game.id)).value;
    final day = startedAt != null ? ' · day ${correspondenceDay(startedAt, DateTime.now())}' : '';
    return SmallBoardPreview(
      padding: padding,
      orientation: game.orientation,
      lastMove: game.lastMove,
      fen: game.fen,
      description: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          UserFullNameWidget.player(
            user: game.opponent,
            rating: game.opponentRating,
            aiLevel: game.opponentAiLevel,
            style: Styles.boardPreviewTitle,
          ),
          Icon(
            game.perf.icon,
            size: 34,
            color: game.isMyTurn
                ? context.lichessColors.brag
                : DefaultTextStyle.of(context).style.color?.withValues(alpha: 0.5),
          ),
          if (game.isMyTurn && game.secondsLeft != null)
            Text(
              relativeDate(context.l10n, DateTime.now().add(Duration(seconds: game.secondsLeft!))) +
                  day,
            )
          else
            Text((game.isMyTurn ? context.l10n.yourTurn : context.l10n.waitingForOpponent) + day),
        ],
      ),
      onTap: () {
        Navigator.of(context).pushHidingTabBar(
          GameScreen.buildRoute(
            source: ExistingGameSource(game.fullId),
            loadingPosition: (
              variant: game.variant,
              fen: game.fen,
              orientation: game.orientation,
              lastMove: game.lastMove,
            ),
          ),
        );
      },
    );
  }
}

/// An ongoing game as a list row (Minimal Mono): a small board, the opponent with a cobalt
/// "Your turn" tag, the speed, and the time left.
class const OngoingGameRow({required final OngoingGame game, final VoidCallback? onTap, super.key})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    // Knightly: how long a correspondence game has run ("day 23").
    final startedAt = game.isRealTime ? null : ref.watch(gameStartProvider(game.id)).value;
    final secondsLeft = game.secondsLeft;
    void openGame() => Navigator.of(context).pushHidingTabBar(
      GameScreen.buildRoute(
        source: ExistingGameSource(game.fullId),
        loadingPosition: (
          variant: game.variant,
          fen: game.fen,
          orientation: game.orientation,
          lastMove: game.lastMove,
        ),
      ),
    );
    return ListTile(
      onTap: onTap ?? openGame,
      leading: BoardThumbnail(
        size: 48,
        orientation: game.orientation,
        fen: game.fen,
        lastMove: game.lastMove,
      ),
      title: Row(
        children: [
          // The user's turn: a cobalt dot before the name.
          if (game.isMyTurn) ...[const YourTurnDot(), const SizedBox(width: 8.0)],
          Flexible(
            child: UserFullNameWidget.player(
              user: game.opponent,
              rating: game.opponentRating,
              aiLevel: game.opponentAiLevel,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      subtitle: Text(
        [
          if (game.isMyTurn) 'Your turn',
          game.perf.title,
          if (game.isRealTime) 'live' else if (!game.isMyTurn) 'their move',
          if (startedAt != null) 'day ${correspondenceDay(startedAt, DateTime.now())}',
        ].join(' · '),
      ),
      trailing: secondsLeft == null
          ? null
          : game.isRealTime
          // The clock, in mono.
          ? Text(
              '${secondsLeft ~/ 60}:${(secondsLeft % 60).toString().padLeft(2, '0')}',
              style: TextStyle(
                fontFamily: Mono.mono,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: scheme.onSurface,
              ),
            )
          : Text(
              relativeDate(context.l10n, DateTime.now().add(Duration(seconds: secondsLeft))),
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
    );
  }
}

/// The user's turn: a small cobalt dot.
class const YourTurnDot({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Your turn',
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: ColorScheme.of(context).primary, shape: BoxShape.circle),
      ),
    );
  }
}
