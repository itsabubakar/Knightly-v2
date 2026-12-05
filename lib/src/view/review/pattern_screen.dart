import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_angle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_theme.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_screen.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/tag_move_sheet.dart' show moveLabel;
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// The lichess puzzle themes to practise for a starter mistake tag.
const kTagPuzzleThemes = {
  'hanging_piece': [PuzzleThemeKey.hangingPiece],
  'missed_tactic': [PuzzleThemeKey.fork, PuzzleThemeKey.pin, PuzzleThemeKey.discoveredAttack],
  'calculation_error': [PuzzleThemeKey.advantage],
  'opening_mistake': [PuzzleThemeKey.opening],
  'endgame_technique': [PuzzleThemeKey.endgame],
};

/// A pattern file: a tag over a period, with the user's description of it, ways to work on it and
/// its cases (the tagged moves).
class const PatternScreen(final String tagId, {required final InsightsRange range, super.key})
    extends ConsumerWidget {
  static Route<dynamic> buildRoute(String tagId, {required InsightsRange range}) =>
      buildScreenRoute(screen: PatternScreen(tagId, range: range));

  Future<void> _editDescription(BuildContext context, WidgetRef ref, String? current) async {
    final controller = TextEditingController(text: current);
    final text = await showAdaptiveDialog<String>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: const Text('Describe the pattern'),
        content: Material(
          type: MaterialType.transparency,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'e.g. I leave pieces behind when I attack on the other wing',
            ),
          ),
        ),
        actions: [
          PlatformDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          PlatformDialogAction(
            cupertinoIsDefaultAction: true,
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
    if (text != null) await ref.read(patternNotesProvider.notifier).save(tagId, text);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tag = ref.read(tagListProvider.notifier).byId(tagId);
    final label = tag?.label ?? tagId;
    final data = ref.watch(insightsProvider(range)).value;
    final description = ref.watch(patternNotesProvider).value?[tagId];
    final stat = [...?data?.mistakes, ...?data?.good].where((s) => s.tagId == tagId).firstOrNull;
    final cases = [
      for (final game in data?.games ?? const IListConst<ReviewedGame>([]))
        for (final moveTag in game.tags)
          if (moveTag.tagId == tagId) (game: game, tag: moveTag),
    ]..sort((a, b) => b.game.info.playedAt.compareTo(a.game.info.playedAt));
    final isMistake = tag?.kind == TagKind.mistake;
    final themes = kTagPuzzleThemes[tagId] ?? const [];

    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(label),
        actions: [
          IconButton(
            tooltip: 'Describe the pattern',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _editDescription(context, ref, description),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 32.0),
        children: [
          if (description != null)
            Container(
              padding: const EdgeInsets.only(left: 12.0),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: scheme.primary, width: 2.0)),
              ),
              child: Text(
                '"$description"',
                style: TextStyle(fontFamily: Mono.serif, fontSize: 17, color: scheme.onSurface),
              ),
            )
          else
            OutlinedButton.icon(
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Describe this pattern in your words'),
              onPressed: () => _editDescription(context, ref, null),
            ),
          if (stat != null) ...[
            const SizedBox(height: 16.0),
            Row(
              children: [
                _Number(value: '${stat.moves}', label: stat.moves == 1 ? 'case' : 'cases'),
                _Number(value: '${stat.lostGames}', label: 'games lost'),
                _Number(
                  value: stat.moves == stat.previousMoves
                      ? '–'
                      : '${stat.moves > stat.previousMoves ? '▲' : '▼'} '
                            '${(stat.moves - stat.previousMoves).abs()}',
                  label: 'vs the period before',
                ),
              ],
            ),
            const SizedBox(height: 12.0),
            SizedBox(height: 44.0, child: Sparkline(values: stat.weekly)),
            Text(
              [
                '8 weeks',
                if (stat.mainPhase case final phase?) 'mostly ${phase.label.toLowerCase()}',
              ].join(' · '),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0),
            ),
          ],
          if (isMistake && cases.isNotEmpty) ...[
            const SizedBox(height: 16.0),
            FilledButton.icon(
              key: const ValueKey('go-through-cases'),
              icon: const Icon(Icons.play_arrow),
              label: Text('Go through the ${cases.length} ${cases.length == 1 ? 'case' : 'cases'}'),
              // Every case: the moves without a puzzle yet get one first, from the engine.
              onPressed: () async {
                final navigator = Navigator.of(context);
                final service = ref.read(mistakePuzzleServiceProvider);
                showAdaptiveDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  // Closed by the code only, once the positions are ready.
                  builder: (_) => const PopScope(
                    canPop: false,
                    child: PlatformAlertDialog(
                      content: Row(
                        children: [
                          CircularProgressIndicator.adaptive(),
                          SizedBox(width: 16.0),
                          Expanded(child: Text('Getting the positions ready…')),
                        ],
                      ),
                    ),
                  ),
                );
                final ids = await service.cardsForMoves([
                  for (final c in cases) (gameId: c.game.info.gameId, ply: c.tag.ply - 1),
                ]);
                navigator.pop();
                if (ids.isEmpty) return;
                await navigator.push(
                  TrainingSessionScreen.buildRoute(title: label, cardIds: ids.toIList()),
                );
              },
            ),
          ],
          if (themes.isNotEmpty) ...[
            const SizedBox(height: 20.0),
            const Text('Work on it', style: Styles.sectionTitle),
            for (final theme in themes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.extension_outlined),
                title: Text('Puzzles: ${theme.l10n(context.l10n).name}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    Navigator.of(context)
                        .pushHidingTabBar(PuzzleScreen.buildRoute(angle: PuzzleTheme(theme))),
              ),
          ],
          const SizedBox(height: 20.0),
          const Text('Cases', style: Styles.sectionTitle),
          if (cases.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                'No moves with this tag in the period.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          for (final c in cases)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('vs ${c.game.info.opponent} · ${moveLabel(c.tag.ply, c.tag.san)}'),
              subtitle: Text(
                [
                  phaseOfPly(c.tag.ply).label,
                  switch (data?.results[c.game.info.gameId.value]) {
                    GameResult.win => 'won',
                    GameResult.loss => 'lost',
                    GameResult.draw => 'drawn',
                    null => null,
                  },
                  ...c.game.tags
                      .where((t) => t.ply == c.tag.ply && t.tagId != tagId)
                      .map(
                        (t) =>
                            'also ${ref.read(tagListProvider.notifier).byId(t.tagId)?.label ?? t.tagId}',
                      ),
                ].nonNulls.join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pushHidingTabBar(
                AnalysisScreen.buildRoute(
                  AnalysisOptions.archivedGame(
                    orientation: c.game.info.orientation,
                    gameId: c.game.info.gameId,
                    initialMoveCursor: c.tag.ply,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class const _Number({required final String value, required final String label})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          Text(
            label,
            style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant, fontSize: 12.0),
          ),
        ],
      ),
    );
  }
}
