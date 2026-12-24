import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/account/ongoing_game.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/relation/following_user.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/view/home/following_carousel.dart';
import 'package:lichess_mobile/src/view/home/today_card.dart';
import 'package:lichess_mobile/src/view/play/ongoing_games_screen.dart';
import 'package:lichess_mobile/src/view/play/quick_game_matrix.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// The Home widgets of the Minimal Mono redesign.
void main() {
  testWidgets('Today: dashes until the numbers are known, then the games of today', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(
        body: TodayCard(recentGames: AsyncLoading<IList<LightExportedGameWithPov>>()),
      ),
    );
    await tester.pumpWidget(app);

    expect(find.text('games today'), findsOneWidget);
    expect(find.text('day streak'), findsOneWidget);
    expect(find.text('level'), findsOneWidget);
    // Logged out, loading: nothing known yet.
    expect(find.text('–'), findsNWidgets(3));

    await tester.pumpWidget(
      await makeTestProviderScopeApp(
        tester,
        home: const Scaffold(
          body: TodayCard(recentGames: AsyncData(IListConst<LightExportedGameWithPov>([]))),
        ),
      ),
    );
    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('quick pairing: the Rapid and Classical grid, Custom, and the Board API note', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: QuickGameMatrix()),
    );
    await tester.pumpWidget(app);

    expect(find.text('Rapid · Classical'), findsOneWidget);
    for (final control in ['10+0', '10+5', '15+10', '30+0', '30+20']) {
      expect(find.text(control), findsOneWidget);
    }
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('Any time'), findsOneWidget);
    expect(find.textContaining("Blitz and Bullet can't be seeked"), findsOneWidget);
  });

  testWidgets('ongoing game row: "Your turn" and the clock of a live game', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: Scaffold(
        body: OngoingGameRow(
          game: OngoingGame(
            id: const GameId('abcdefgh'),
            fullId: const GameFullId('abcdefgh1234'),
            orientation: Side.white,
            fen: kInitialFEN,
            perf: Perf.rapid,
            speed: Speed.rapid,
            variant: Variant.standard,
            opponent: const LightUser(id: UserId('marcop'), name: 'MarcoP'),
            isMyTurn: true,
            secondsLeft: 358,
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);

    expect(find.text('MarcoP'), findsOneWidget);
    expect(find.byType(YourTurnDot), findsOneWidget);
    expect(find.text('Your turn · Rapid · live'), findsOneWidget);
    expect(find.text('5:58'), findsOneWidget);
  });

  testWidgets('friends: playing first with Watch, the others with Challenge', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(
        body: FollowingCarousel(
          AsyncData(
            IListConst([
              FollowingUser(
                user: LightUser(id: UserId('lena_k'), name: 'Lena_K'),
              ),
              FollowingUser(
                user: LightUser(id: UserId('tomasz88'), name: 'tomasz88', isOnline: true),
                playing: true,
              ),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);

    expect(findSectionHeader('Friends online'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    // Playing first.
    expect(
      tester.getTopLeft(find.text('tomasz88')).dy,
      lessThan(tester.getTopLeft(find.text('Lena_K')).dy),
    );
    expect(find.text('Watch'), findsOneWidget);
    expect(find.text('Challenge'), findsOneWidget);
  });
}
