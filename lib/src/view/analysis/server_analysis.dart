import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_report.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_source.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/board_api/board_api.dart';
import 'package:lichess_mobile/src/model/game/player.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_results.dart';
import 'package:lichess_mobile/src/widgets/acpl_chart.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/game_summary_table.dart';
import 'package:material_ui/material_ui.dart';

class const ServerAnalysisSummary({
  required final ServerAnalysisSource? serverAnalysisSource,
  required final PlayersAnalysis? playersAnalysis,
  required final IMap<String, String> pgnHeaders,
  required final AcplChartParams? acplChartParams,
  required final Future<void> Function() onRequestServerAnalysis,

  /// The report of the analysis shown (Knightly's results), if there's one.
  final AnalysisReport? report,

  /// Goes to a move of the main line, by its index (the key moments).
  final void Function(int index)? onJumpToMove,

  /// Whether to hide the evaluations and the engine's moves in the key moments (the user's own
  /// game, until they have reviewed it).
  final bool hideEngine = false,

  /// Whose analysis is shown (Knightly's or lichess's), and the choice between them when the game
  /// has both (null when it doesn't).
  final AnalysisSource? shownSource,
  final void Function(AnalysisSource source)? onSwitchSource,

  /// Makes Knightly's analysis too, for a game that has only lichess's.
  final VoidCallback? onAnalyseOnPhone,
  final LightUser? whiteUser,
  final LightUser? blackUser,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analysisPrefs = ref.watch(analysisPreferencesProvider);

    final currentGameAnalysis = ref.watch(currentAnalysisProvider);

    final serverAnalysisAllowed = serverAnalysisSource != null;
    if (analysisPrefs.enableServerAnalysis == false || !serverAnalysisAllowed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16.0),
          child: Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              const Spacer(),
              Text(context.l10n.computerAnalysisDisabled),
              if (serverAnalysisAllowed)
                FilledButton.tonal(
                  onPressed: () {
                    ref.read(analysisPreferencesProvider.notifier).toggleServerAnalysis();
                  },
                  child: Text(context.l10n.enable),
                ),
              const Spacer(),
            ],
          ),
        ),
      );
    }

    return playersAnalysis != null
        ? ListView(
            children: [
              // Knightly's analysis or lichess's, when the game has both.
              if (onSwitchSource != null && shownSource != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
                  child: SegmentedButton<AnalysisSource>(
                    key: const ValueKey('analysis-source'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: AnalysisSource.knightly, label: Text('Knightly')),
                      ButtonSegment(value: AnalysisSource.lichess, label: Text('lichess')),
                    ],
                    selected: {shownSource!},
                    onSelectionChanged: (selection) => onSwitchSource!(selection.first),
                  ),
                )
              else if (onAnalyseOnPhone != null)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8.0, right: 8.0),
                    child: TextButton(
                      onPressed: onAnalyseOnPhone,
                      child: const Text('Also analyse on your phone'),
                    ),
                  ),
                ),
              if (serverAnalysisSource == currentGameAnalysis)
                Padding(
                  padding: const EdgeInsets.only(top: 16.0),
                  // Knightly's analysis is shown at once, then refined by a deeper pass.
                  child: ref.watch(useBoardApiProvider)
                      ? const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8.0),
                            Text('Analysing on your phone...'),
                          ],
                        )
                      : const WaitingForServerAnalysis(),
                ),

              // Knightly's quick analysis: the deep one when asked for.
              if (serverAnalysisSource != currentGameAnalysis)
                switch (ref.watch(localAnalysisIsDeepProvider(serverAnalysisSource!))) {
                  false => Padding(
                    padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 0.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.tonal(
                          key: const ValueKey('deep-analysis'),
                          onPressed: () => ref
                              .read(serverAnalysisServiceProvider)
                              .requestDeepAnalysis(serverAnalysisSource!),
                          child: const Text('Deep analysis'),
                        ),
                        const SizedBox(height: 4.0),
                        Text(
                          'More precise: about a second a move. It refines the judgements.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: ColorScheme.of(context).onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  true => Padding(
                    padding: const EdgeInsets.only(top: 16.0),
                    child: Text(
                      'Deep analysis',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: ColorScheme.of(context).onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  null => const SizedBox.shrink(),
                },
              if (acplChartParams != null)
                AcplChart(
                  params: acplChartParams!,
                  dotColors: report != null
                      ? analysisGraphDots(report!, Theme.of(context).brightness)
                      : null,
                ),
              if (report != null && onJumpToMove != null)
                AnalysisResults(
                  report: report!,
                  playersAnalysis: playersAnalysis!,
                  whiteName: whiteUser?.name ?? pgnHeaders['White'] ?? 'White',
                  blackName: blackUser?.name ?? pgnHeaders['Black'] ?? 'Black',
                  onJumpToMove: onJumpToMove!,
                  hideEngine: hideEngine,
                )
              else
                GameSummaryTable(
                  pgnHeaders: pgnHeaders,
                  playersAnalysis: playersAnalysis!,
                  whiteUser: whiteUser,
                  blackUser: blackUser,
                ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Spacer(),
              if (currentGameAnalysis == serverAnalysisSource)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 16.0),
                    child: WaitingForServerAnalysis(),
                  ),
                )
              else
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16.0),
                    child: Builder(
                      builder: (context) {
                        Future<void>? pendingRequest;
                        return StatefulBuilder(
                          builder: (context, setState) {
                            return FutureBuilder<void>(
                              future: pendingRequest,
                              builder: (context, snapshot) {
                                return FilledButton.tonal(
                                  // Knightly analyses games on the phone: an account is
                                  // only needed for lichess's analysis (a study chapter).
                                  onPressed:
                                      ref.watch(authControllerProvider) == null &&
                                          !(serverAnalysisSource != null &&
                                              ref
                                                  .read(serverAnalysisServiceProvider)
                                                  .analysesOnPhone(serverAnalysisSource!))
                                      ? () {
                                          showSnackBar(
                                            context,
                                            context.l10n.youNeedAnAccountToDoThat,
                                          );
                                        }
                                      : snapshot.connectionState == ConnectionState.waiting
                                      ? null
                                      : () {
                                          setState(() {
                                            pendingRequest = onRequestServerAnalysis().catchError((
                                              Object e,
                                            ) {
                                              if (context.mounted) {
                                                showSnackBar(
                                                  context,
                                                  e.toString(),
                                                  type: SnackBarType.error,
                                                );
                                              }
                                            });
                                          });
                                        },
                                  child: Text(context.l10n.requestAComputerAnalysis),
                                );
                              },
                            );
                          },
                        );
                      },
                    ),
                  ),
                ),
              const Spacer(),
            ],
          );
  }
}

class const WaitingForServerAnalysis({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.max,
      children: [
        Image.asset('assets/images/stockfish/icon.webp', width: 30, height: 30),
        const SizedBox(width: 8.0),
        Text(context.l10n.waitingForAnalysis),
        const SizedBox(width: 8.0),
        const CircularProgressIndicator.adaptive(),
      ],
    );
  }
}
