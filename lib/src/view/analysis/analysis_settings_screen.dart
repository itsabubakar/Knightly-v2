import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_preferences.dart';
import 'package:lichess_mobile/src/model/settings/general_preferences.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/engine_settings_widget.dart';
import 'package:lichess_mobile/src/view/explorer/opening_explorer_settings.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/settings.dart';
import 'package:material_ui/material_ui.dart';

class const AnalysisSettingsScreen(final AnalysisOptions options) extends ConsumerWidget {
  static Route<dynamic> buildRoute({required AnalysisOptions options}) {
    return buildScreenRoute(screen: AnalysisSettingsScreen(options));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctrlProvider = analysisControllerProvider(options);
    final prefs = ref.watch(analysisPreferencesProvider);
    final asyncState = ref.watch(ctrlProvider);
    final isSoundEnabled = ref.watch(generalPreferencesProvider).isSoundEnabled;

    if (asyncState case AsyncError(:final error)) {
      debugPrint('Error loading analysis: $error');
    }

    // The same tree in every state, so that the scaffold and its app bar are updated, not replaced,
    // once the analysis is loaded.
    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text(context.l10n.settingsSettings)),
      body: switch (asyncState) {
        AsyncData(:final value) => ListView(
          children: [
            ListSection(
              header: const SettingsSectionTitle('Display'),
              children: [
                SwitchSettingTile(
                  title: Text(context.l10n.sound),
                  value: isSoundEnabled,
                  onChanged: (value) {
                    ref.read(generalPreferencesProvider.notifier).toggleSoundEnabled();
                  },
                ),
                SwitchSettingTile(
                  title: Text(context.l10n.inlineNotation),
                  subtitle: const Text('Moves as a paragraph instead of a table'),
                  value: prefs.inlineNotation,
                  onChanged: (value) =>
                      ref.read(analysisPreferencesProvider.notifier).toggleInlineNotation(),
                ),
                // Knightly: the user's own comments, apart from the computer's.
                SwitchSettingTile(
                  title: const Text('Show my comments'),
                  subtitle: const Text('Your notes on moves'),
                  value: prefs.showUserComments,
                  onChanged: (_) =>
                      ref.read(analysisPreferencesProvider.notifier).toggleUserComments(),
                ),
                SwitchSettingTile(
                  title: Text(context.l10n.mobileShowEngineLines),
                  subtitle: const Text('The lines panel under the board'),
                  value: prefs.showEngineLines,
                  onChanged: (value) =>
                      ref.read(analysisPreferencesProvider.notifier).toggleShowEngineLines(),
                ),
                ListTile(
                  title: Text(context.l10n.openingExplorer),
                  onTap: () => showAdaptiveBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => const OpeningExplorerSettings(),
                  ),
                ),
              ],
            ),
            if (value.isComputerAnalysisAllowed) ...[
              ListSection(
                header: SettingsSectionTitle(context.l10n.computerAnalysis),
                children: [
                  SwitchSettingTile(
                    title: Text(context.l10n.mobileServerAnalysis),
                    subtitle: const Text('The analysis of the whole game'),
                    value: prefs.enableServerAnalysis,
                    onChanged: (_) {
                      ref.read(analysisPreferencesProvider.notifier).toggleServerAnalysis();
                    },
                  ),
                  SwitchSettingTile(
                    title: Text(context.l10n.mobileShowEvaluationGauge),
                    value: prefs.showEvaluationGauge,
                    onChanged: (value) =>
                        ref.read(analysisPreferencesProvider.notifier).toggleShowEvaluationGauge(),
                  ),
                  // Knightly: in the user's own games, the engine waits for the end of the review.
                  SwitchSettingTile(
                    key: const ValueKey('hide-engine-until-reviewed'),
                    title: const Text("Hide the engine until I've reviewed"),
                    subtitle: const Text(
                      'In your games: no eval bar, engine lines or best move until the last move. '
                      'Mistakes stay marked.',
                    ),
                    value: prefs.hideEngineUntilReviewed,
                    onChanged: (_) => ref
                        .read(analysisPreferencesProvider.notifier)
                        .toggleHideEngineUntilReviewed(),
                  ),
                  SwitchSettingTile(
                    title: Text(context.l10n.toggleGlyphAnnotations),
                    subtitle: const Text('?!, ?, ?? and ! next to moves'),
                    value: prefs.showAnnotations,
                    onChanged: (_) =>
                        ref.read(analysisPreferencesProvider.notifier).toggleAnnotations(),
                  ),
                  SwitchSettingTile(
                    title: const Text('Show computer comments'),
                    value: prefs.showPgnComments,
                    onChanged: (_) =>
                        ref.read(analysisPreferencesProvider.notifier).togglePgnComments(),
                  ),
                ],
              ),
              EngineSettingsWidget(
                onSetEngineSearchTime: (value) {
                  ref.read(ctrlProvider.notifier).setEngineSearchTime(value);
                },
                onSetEngineCores: (value) {
                  ref.read(ctrlProvider.notifier).setEngineCores(value);
                },
                onSetNumEvalLines: (value) {
                  ref.read(ctrlProvider.notifier).setNumEvalLines(value);
                },
              ),
            ],
          ],
        ),
        AsyncError() => const SizedBox.shrink(),
        _ => const CenterLoadingIndicator(),
      },
    );
  }
}
