import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/icon_extensions.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/offline_computer/offline_computer_game_screen.dart';
import 'package:lichess_mobile/src/view/over_the_board/over_the_board_screen.dart';
import 'package:lichess_mobile/src/view/play/correspondence_challenges_screen.dart';
import 'package:lichess_mobile/src/view/play/create_challenge_bottom_sheet.dart';
import 'package:lichess_mobile/src/view/play/create_game_widget.dart';
import 'package:lichess_mobile/src/view/play/play_lichess_ai_sheet.dart';
import 'package:lichess_mobile/src/view/tournament/tournament_list_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

class const PlayMenu({
  /// The navigator where the screens are pushed, by default the navigator of the menu.
  ///
  /// In a sheet on the root navigator, the navigator of the screen that presents it, so that the
  /// screens are pushed in the current tab and hide the tab bar there.
  final NavigatorState? navigator,

  /// The lichess AI's choices in the menu (the Play tab) rather than a row opening its sheet.
  final bool inlineAi = false,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connectionStatus = ref.watch(lichessConnectionStatusProvider);
    final navigator = this.navigator ?? Navigator.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 24.0),
          child: CreateGameWidget(navigator: navigator),
        ),
        _Section(
          header: 'Play the AI',
          children: [
            // Knightly: a live game against Stockfish on lichess, through the Board API.
            if (inlineAi)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child:
                    ref.watch(authControllerProvider) != null &&
                        connectionStatus == LichessConnectionStatus.online
                    ? PlayLichessAiForm(navigator: navigator)
                    : const Text('Sign in and go online to play the lichess AI.'),
              )
            else
              ListTile(
                enabled:
                    connectionStatus == LichessConnectionStatus.online &&
                    ref.watch(authControllerProvider) != null,
                onTap: () {
                  // Pops the play bottom sheet
                  Navigator.of(context).popUntil((route) => route is! PopupRoute);
                  showAdaptiveBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useRootNavigator: true,
                    builder: (_) => PlayLichessAiSheet(navigator: navigator),
                  );
                },
                leading: const Icon(Icons.smart_toy_outlined),
                title: const Text('Play the lichess AI'),
                subtitle: const Text('Live, levels 1 to 8'),
              ),
            ListTile(
              onTap: () {
                // Pops the play bottom sheet
                Navigator.of(context).popUntil((route) => route is! PopupRoute);
                navigator.pushHidingTabBar(OfflineComputerGameScreen.buildRoute());
              },
              leading: const Icon(Icons.memory),
              title: Text(context.l10n.playAgainstComputer),
            ),
          ],
        ),
        _Section(
          header: 'Play a friend',
          children: [
            ListTile(
              enabled: connectionStatus == LichessConnectionStatus.online,
              onTap: () {
                // Pops the play bottom sheet
                Navigator.of(context).popUntil((route) => route is! PopupRoute);
                showAdaptiveBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useRootNavigator: true,
                  builder: (_) => CreateChallengeBottomSheet(navigator: navigator),
                );
              },
              leading: const Icon(Icons.person),
              title: Text(context.l10n.challengeAFriend),
            ),
            ListTile(
              onTap: () {
                // Pops the play bottom sheet
                Navigator.of(context).popUntil((route) => route is! PopupRoute);
                navigator.pushHidingTabBar(OverTheBoardScreen.buildRoute());
              },
              leading: const Icon(Icons.table_restaurant_outlined),
              title: Text(context.l10n.mobileOverTheBoard),
            ),
          ],
        ),
        _Section(
          header: 'Correspondence and tournaments',
          children: [
            ListTile(
              enabled: connectionStatus == LichessConnectionStatus.online,
              onTap: () {
                // Pops the play bottom sheet
                Navigator.of(context).popUntil((route) => route is! PopupRoute);
                navigator.push(TournamentListScreen.buildRoute());
              },
              leading: const Icon(Icons.emoji_events_outlined),
              title: Text(context.l10n.tournaments),
              subtitle: const Text('Rapid and Classical'),
            ),
            ListTile(
              enabled: connectionStatus == LichessConnectionStatus.online,
              onTap: () {
                // Pops the play bottom sheet
                Navigator.of(context).popUntil((route) => route is! PopupRoute);
                navigator.pushHidingTabBar(CorrespondenceChallengesScreen.buildRoute());
              },
              leading: Icon(Perf.correspondence.icon),
              title: Text(context.l10n.correspondence),
            ),
          ],
        ),
      ],
    );
  }
}

class const _Section({required final String header, required final List<Widget> children})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ListSection(
      header: Text(header),
      hasLeading: true,
      materialFilledCard: true,
      children: children,
    );
  }
}
