import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_repository_providers.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_angle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_theme.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_screen.dart';
import 'package:lichess_mobile/src/view/review/review_widgets.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_action_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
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
///
/// From the weekly review ([usual] given), it's the week's: its moves against the usual week, and
/// how each case went in the week's redo ([redone], by "gameId:ply" of the tagged move).
class const PatternScreen(
  final String tagId, {
  required final InsightsRange range,

  /// The tag's usual moves in a week: the screen is the weekly review's.
  final double? usual,
  final IMap<String, bool> redone = const IMapConst({}),
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute(
    String tagId, {
    required InsightsRange range,
    double? usual,
    IMap<String, bool> redone = const IMapConst({}),
  }) => buildScreenRoute(
    screen: PatternScreen(tagId, range: range, usual: usual, redone: redone),
  );

  @override
  ConsumerState<PatternScreen> createState() => _PatternScreenState();
}

class _PatternScreenState() extends ConsumerState<PatternScreen> {
  /// The cases whose note was revealed ("gameId:ply"): a note can give the move away.
  ISet<String> _revealed = const ISetConst({});

  Future<void> _editDescription(String? current) async {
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
    if (text != null) await ref.read(patternNotesProvider.notifier).save(widget.tagId, text);
  }

  /// Every case on the analysis board of its game, at the move, one after the other: nothing to
  /// prepare, the games are on the phone.
  void _goThroughCases(List<({ReviewedGame game, MoveTag tag})> cases, String label) {
    // A game's cases together, in the order of the game.
    final games = [for (final c in cases) c.game.info.gameId]
        .fold(<GameId>[], (list, id) => list.contains(id) ? list : (list..add(id)));
    final sorted = [...cases]
      ..sort((a, b) {
        final byGame = games
            .indexOf(a.game.info.gameId)
            .compareTo(games.indexOf(b.game.info.gameId));
        return byGame != 0 ? byGame : a.tag.ply.compareTo(b.tag.ply);
      });
    openTagQueue(
      context,
      TagQueue(
        kind: TagQueueKind.cases,
        label: label,
        items: [
          for (final c in sorted)
            TagQueueItem(
              gameId: c.game.info.gameId,
              ply: c.tag.ply,
              san: c.tag.san,
              orientation: c.game.info.orientation,
              opponent: c.game.info.opponent,
            ),
        ].toIList(),
      ),
    );
  }

  /// The cases as puzzles, in the one review flow. It opens at once: those made already first,
  /// the others made while the user solves.
  void _redoCases(List<({ReviewedGame game, MoveTag tag})> cases, String label) =>
      Navigator.of(context).pushHidingTabBar(
        TrainingSessionScreen.buildRoute(
          title: label.capitalized,
          label: label.capitalized,
          moves: [for (final c in cases) (gameId: c.game.info.gameId, ply: c.tag.ply - 1)]
              .toIList(),
        ),
      );

  void _openPuzzles(List<PuzzleThemeKey> themes) {
    void open(PuzzleThemeKey theme) =>
        Navigator.of(context).pushHidingTabBar(PuzzleScreen.buildRoute(angle: PuzzleTheme(theme)));
    if (themes.length == 1) return open(themes.single);
    showAdaptiveActionSheet<void>(
      context: context,
      actions: [
        for (final theme in themes)
          BottomSheetAction(
            makeLabel: (context) => Text(theme.l10n(context.l10n).name),
            onPressed: () => open(theme),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final tagId = widget.tagId;
    final week = widget.usual != null;
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    // What Knightly said of the cases it tagged (auto tagging).
    final autoNotes = ref.watch(autoTagNotesProvider).value;
    final tag = tagList.byId(tagId);
    final label = tag?.label ?? tagId;
    final data = ref.watch(insightsProvider(widget.range)).value;
    final description = ref.watch(patternNotesProvider).value?[tagId];
    final stat = [...?data?.mistakes, ...?data?.good].where((s) => s.tagId == tagId).firstOrNull;
    final cases = [
      for (final game in data?.games ?? const IListConst<ReviewedGame>([]))
        for (final moveTag in game.tags)
          if (moveTag.tagId == tagId) (game: game, tag: moveTag),
    ]..sort((a, b) => b.game.info.playedAt.compareTo(a.game.info.playedAt));
    final isMistake = tag?.kind == TagKind.mistake;
    final themes = kTagPuzzleThemes[tagId] ?? const <PuzzleThemeKey>[];
    final days = widget.range.to.difference(widget.range.from).inDays;
    final phase = stat?.mainPhase;
    final inPhase = phase == null ? 0 : cases.where((c) => phaseOfPly(c.tag.ply) == phase).length;

    return PlatformScaffold(
      appBar: PlatformAppBar(
        borderless: true,
        title: week ? Text(label) : null,
        actions: [
          IconButton(
            tooltip: 'Describe the pattern',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _editDescription(description),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16.0,
          8.0,
          16.0,
          32.0,
        ).add(MediaQuery.paddingOf(context)),
        children: [
          if (!week) ...[
            Text(
              'PATTERN · ${days == 7 ? 'THIS WEEK' : '$days DAYS'}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4.0),
            ReviewTitle(label),
            if (tag?.meaning case final meaning?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12.0),
                child: Text(meaning, key: const ValueKey('tag-meaning'), style: muted),
              ),
            if (description != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14.0),
                padding: const EdgeInsets.fromLTRB(12.0, 4.0, 0.0, 4.0),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: scheme.primary, width: 2.0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '"$description"',
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 16,
                        height: 1.35,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text('Your description', style: muted.copyWith(fontSize: 11.5)),
                  ],
                ),
              )
            else if (cases.length >= 3)
              MonoRow(
                key: const ValueKey('describe-pattern'),
                leading: Icon(Icons.edit_outlined, size: 18, color: scheme.onSurface),
                title: 'Describe it in your words',
                subtitle: 'Putting a pattern into words is how you learn to see it coming',
                onTap: () => _editDescription(null),
              ),
          ],
          if (stat != null)
            StatStrip(
              valueSize: week ? 24 : 30,
              dividers: true,
              // Outside a week: how the cases moved against the period before, and how the games
              // with them ended.
              trends: week || stat.moves == stat.previousMoves
                  ? const {}
                  : {
                      0:
                          '${stat.moves > stat.previousMoves ? '▲' : '▼'} '
                          '${(stat.moves - stat.previousMoves).abs()}',
                    },
              below: week
                  ? const {}
                  : {
                      if (data != null)
                        2: '${stat.wonGames} won · ${stat.drawnGames} drawn'
                      else
                        1: '${stat.wonGames} won · ${stat.drawnGames} drawn',
                    },
              stats: week
                  ? [
                      (value: '${stat.moves}', label: 'this week'),
                      if (data != null)
                        (value: '${stat.games}', label: 'of ${data.gamesCounted} games'),
                      (value: _usualText(widget.usual!), label: 'usual'),
                      if (phase != null)
                        (value: '$inPhase', label: 'in ${phase.label.toLowerCase()}s'),
                    ]
                  : [
                      (value: '${stat.moves}', label: stat.moves == 1 ? 'case' : 'cases'),
                      if (data != null)
                        (value: '${stat.games}', label: 'games, of ${data.gamesCounted}'),
                      (value: '${stat.lostGames}', label: 'games lost'),
                    ],
            ),
          if (!week && isMistake && cases.isNotEmpty) ...[
            const SizedBox(height: 14.0),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('go-through-cases'),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(
                  'Go through the ${cases.length} ${cases.length == 1 ? 'case' : 'cases'}',
                ),
                onPressed: () => _goThroughCases(cases, label),
              ),
            ),
          ],
          if (!week && (themes.isNotEmpty || (isMistake && cases.isNotEmpty))) ...[
            const SizedBox(height: 28.0),
            const ListSectionHeader(title: Text('Practise it')),
            if (isMistake && cases.isNotEmpty)
              MonoRow(
                key: const ValueKey('redo-cases'),
                leading: Icon(Icons.undo, size: 18, color: scheme.onSurface),
                title: 'Redo them as puzzles',
                subtitle:
                    '${cases.length} ${cases.length == 1 ? 'position' : 'positions'} · find the move',
                trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                onTap: () => _redoCases(cases, label),
              ),
            for (final theme in themes)
              MonoRow(
                leading: Icon(Icons.extension_outlined, size: 18, color: scheme.onSurface),
                title: 'Puzzles: ${theme.l10n(context.l10n).name}',
                subtitle: 'The lichess theme for this pattern',
                trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                onTap: () => _openPuzzles([theme]),
              ),
          ],
          SizedBox(height: week ? 4.0 : 28.0),
          if (!week)
            ListSectionHeader(
              title: const Text('Cases'),
              trailing: cases.length > 1 ? const Text('newest first') : null,
            ),
          if (cases.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text('No moves with this tag in the period.', style: muted),
            ),
          for (final c in cases)
            () {
              final key = '${c.game.info.gameId.value}:${c.tag.ply}';
              final result = switch (data?.results[c.game.info.gameId.value]) {
                GameResult.win => 'won',
                GameResult.loss => 'lost',
                GameResult.draw => 'drawn',
                null => null,
              };
              void open() => Navigator.of(context).pushHidingTabBar(
                AnalysisScreen.buildRoute(
                  AnalysisOptions.archivedGame(
                    orientation: c.game.info.orientation,
                    gameId: c.game.info.gameId,
                    initialMoveCursor: c.tag.ply,
                  ),
                ),
              );
              return MonoRow(
                key: ValueKey('case-$key'),
                // The weekly review shows the move played; the pattern file the position before.
                leading: MoveThumbnail(
                  gameId: c.game.info.gameId,
                  ply: week ? c.tag.ply : c.tag.ply - 1,
                  orientation: c.game.info.orientation,
                ),
                title: 'vs ${c.game.info.opponent} · move ${(c.tag.ply + 1) ~/ 2}',
                subtitle: [
                  if (autoNotes?[autoNoteKey(c.game.info.gameId.value, c.tag.ply, tagId)]
                      case final note? when !week)
                    note.reason
                  else
                    phaseOfPly(c.tag.ply).label.toLowerCase(),
                  if (week)
                    switch (widget.redone[key]) {
                      true => 'redo solved',
                      false => 'redo missed',
                      null => 'not redone',
                    }
                  else ...[
                    ?result,
                    ...c.game.tags
                        .where((t) => t.ply == c.tag.ply && t.tagId != tagId)
                        .map((t) => 'also ${tagList.byId(t.tagId)?.label ?? t.tagId}'),
                  ],
                ].join(' · ').capitalized,
                trailing: week
                    ? Consumer(
                        builder: (context, ref, _) {
                          final game = ref.watch(archivedGameProvider(c.game.info.gameId)).value;
                          final moves = game == null || c.tag.ply >= game.steps.length
                              ? null
                              : [
                                  for (final step in game.steps.skip(1).take(c.tag.ply))
                                    step.sanMove!.move.uci,
                                ].join(' ');
                          final note = moves == null
                              ? null
                              : ref
                                    .watch(
                                      moveNoteProvider((
                                        gameId: c.game.info.gameId.value,
                                        moves: moves,
                                      )),
                                    )
                                    .value;
                          if (note == null) {
                            return Text('–', style: muted);
                          }
                          return _revealed.contains(key)
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 120.0),
                                  child: Text(
                                    '"$note"',
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: Mono.serif,
                                      fontSize: 13,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                )
                              : InkWell(
                                  key: ValueKey('reveal-note-$key'),
                                  onTap: () => setState(() => _revealed = _revealed.add(key)),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6.0),
                                    child: Text('Note', style: muted),
                                  ),
                                );
                        },
                      )
                    : Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                onTap: open,
              );
            }(),
          if (week && (themes.isNotEmpty || (isMistake && cases.isNotEmpty))) ...[
            const SizedBox(height: 28.0),
            const ListSectionHeader(title: Text('Practise it')),
            if (themes.isNotEmpty)
              MonoRow(
                leading: Icon(Icons.track_changes, size: 18, color: scheme.onSurface),
                title: 'Puzzles: ${themes.map((t) => t.l10n(context.l10n).name).join(', ')}',
                subtitle: themes.length == 1
                    ? 'The lichess theme closest to your cases'
                    : 'Lichess themes closest to your cases',
                trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                onTap: () => _openPuzzles(themes),
              ),
            if (isMistake && cases.isNotEmpty)
              MonoRow(
                key: const ValueKey('redo-cases'),
                leading: Icon(Icons.undo, size: 18, color: scheme.onSurface),
                title: 'All your $label positions',
                subtitle: '${cases.length} ${cases.length == 1 ? 'position' : 'positions'} to redo',
                trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                divider: false,
                onTap: () => _redoCases(cases, label),
              ),
          ],
        ],
      ),
    );
  }
}

String _usualText(double value) => value.toStringAsFixed(value % 1 == 0 ? 0 : 1);

extension on String {
  /// With its first letter in capital.
  String get capitalized => isEmpty ? this : '${this[0].toUpperCase()}${substring(1)}';
}
