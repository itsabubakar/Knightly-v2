import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_preferences.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/move_judgement.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/analysis/review_lock.dart';
import 'package:lichess_mobile/src/view/review/tag_list_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

/// The [ReviewedGameInfo] of [game], seen from [mySide].
ReviewedGameInfo reviewedGameInfo(BuildContext context, ExportedGame game, Side mySide) => (
  gameId: game.id,
  opponent: game.playerOf(mySide.opposite).fullName(context.l10n),
  playedAt: game.data.lastMoveAt,
  orientation: mySide,
  plies: game.steps.length - 1,
);

/// The label of the move played at [ply] (the number of half moves made), e.g. "14. Nxe5" or
/// "14… Nxe5".
String moveLabel(int ply, String san) =>
    ply.isOdd ? '${(ply + 1) ~/ 2}. $san' : '${ply ~/ 2}… $san';

/// The verdict of lichess's computer analysis on a move, from its NAGs, if a mistake.
String? analysisVerdict(Iterable<int>? nags) => switch (nags) {
  final n? when n.contains(4) => 'Blunder',
  final n? when n.contains(2) => 'Mistake',
  final n? when n.contains(6) => 'Inaccuracy',
  _ => null,
};

/// What changed in a review between [before] and [after], as the message shown when the sheet
/// closes: the move tags added with their XP, and the game tags added. Null when nothing was added.
String? reviewChangeMessage(
  GameReviewState? before,
  GameReviewState after, {
  required String Function(String tagId) tagLabel,
  required String Function(String tagId) verdictLabel,
}) {
  final had = {
    for (final tag in before?.tags ?? const IListConst<MoveTag>([])) (tag.ply, tag.tagId),
  };
  final added = [
    for (final tag in after.tags)
      if (!had.contains((tag.ply, tag.tagId))) tag.tagId,
  ];
  final newVerdicts = after.verdicts.where((id) => !(before?.verdicts.contains(id) ?? false));
  final parts = [
    if (added.isNotEmpty)
      'Tagged ${added.map(tagLabel).join(', ')} · +${added.length * kMoveTaggedXp} XP',
    if (newVerdicts.isNotEmpty) 'Game tagged · ${newVerdicts.map(verdictLabel).join(', ')}',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Opens the review sheet ([TagMoveSheet]) of the user's game and, once it's closed, says what was
/// tagged ("Tagged Hanging piece · +5 XP", "Game tagged · Good fight").
/// How the review sheet was closed: Done (or Save · next), Not a mistake; null if dragged down.
enum ReviewSheetExit() {
  done,
  notAMistake,
}

/// Shows the [TagMoveSheet], then tells what changed.
///
/// [doneLabel] names the Done button ("Save · next" in the moves to tag), and [notAMistake] adds a
/// button taking the move off the moves to tag.
Future<ReviewSheetExit?> showReviewSheet(
  BuildContext context,
  WidgetRef ref, {
  required ReviewedGameInfo info,
  required int? ply,
  required String? san,
  required AnalysisOptions options,
  required UciPath path,
  String? verdict,
  ReviewSheetTab initialTab = ReviewSheetTab.move,
  String doneLabel = 'Done',
  bool notAMistake = false,
}) async {
  final provider = gameReviewProvider(info.gameId);
  // Kept alive while the sheet is open, so that the change can be told afterwards.
  final keep = ref.listenManual(provider, (_, _) {});
  final before = ref.read(provider).value;
  final snackBar = SnackBarPresenter.of(context);
  try {
    final exit = await showAdaptiveBottomSheet<ReviewSheetExit>(
      context: context,
      isScrollControlled: true,
      builder: (_) => TagMoveSheet(
        info: info,
        ply: ply,
        san: san,
        options: options,
        path: path,
        verdict: verdict,
        initialTab: initialTab,
        doneLabel: doneLabel,
        notAMistake: notAMistake,
      ),
    );
    final after = await ref.read(provider.future);
    final tagList = ref.read(tagListProvider.notifier);
    final verdictList = ref.read(verdictTagListProvider.notifier);
    final message = reviewChangeMessage(
      before,
      after,
      tagLabel: (id) => tagList.byId(id)?.label ?? id,
      verdictLabel: (id) => verdictList.byId(id)?.label ?? id,
    );
    if (message != null && snackBar.mounted) {
      snackBar.show(message, duration: const Duration(seconds: 2));
    }
    return exit;
  } finally {
    keep.close();
  }
}

/// The tabs of [TagMoveSheet].
enum ReviewSheetTab() {
  move,
  game,
}

/// Puts tags on the move at [ply] of the user's game and a note on it (the Move tab), and tags the
/// whole game (the Game tab).
///
/// Suggests what to tag from lichess's computer analysis ([verdict]), and from the engine of the
/// analysis board, which compares the positions before and after the move.
///
/// Without a move (the board on the starting position), only the Game tab.
class const TagMoveSheet({
  required final ReviewedGameInfo info,

  /// The move: null on the starting position.
  required final int? ply,
  required final String? san,

  /// The analysis of the game, whose engine judges the move.
  required final AnalysisOptions options,

  /// The path of the move in the analysis tree.
  required final UciPath path,

  /// The verdict of lichess's computer analysis on the move (see [analysisVerdict]), suggesting to
  /// tag it.
  final String? verdict,

  /// The tab the sheet opens on.
  final ReviewSheetTab initialTab = ReviewSheetTab.move,

  /// The Done button's label.
  final String doneLabel = 'Done',

  /// Whether to offer "Not a mistake" (the moves to tag).
  final bool notAMistake = false,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<TagMoveSheet> createState() => _TagMoveSheetState();
}

class _TagMoveSheetState() extends ConsumerState<TagMoveSheet> with SingleTickerProviderStateMixin {
  /// Whether the engine is being asked to judge the move.
  bool _checking = false;

  /// Whether there is a move to tag (not on the starting position).
  bool get _hasMove => widget.ply != null && widget.san != null;

  /// The Move and Game tabs; the Game tab alone without a move.
  late final _tabs = TabController(
    length: _hasMove ? 2 : 1,
    initialIndex: _hasMove ? widget.initialTab.index : 0,
    vsync: this,
  )..addListener(_onTabChanged);

  ReviewSheetTab get _tab => _hasMove ? ReviewSheetTab.values[_tabs.index] : ReviewSheetTab.game;

  /// The user's note on the move, set from the analysis once it's loaded, and saved when the sheet
  /// closes (Done, or dragged down).
  final _comment = TextEditingController();
  String? _loadedComment;

  /// Kept from the start: the note is saved in [dispose], where the ref can't be read.
  late final AnalysisController _analysis;

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    setState(() {});
    FocusScope.of(context).unfocus();
  }

  @override
  void initState() {
    super.initState();
    _analysis = ref.read(analysisControllerProvider(widget.options).notifier);
  }

  /// Saves the note on the move if it changed.
  void _saveNote() {
    final loaded = _loadedComment;
    if (loaded != null && _comment.text.trim() != loaded.trim()) {
      _analysis.setMoveComment(widget.path, _comment.text);
      _loadedComment = _comment.text;
    }
  }

  @override
  void dispose() {
    // Dragged down rather than Done: the note is kept too.
    _saveNote();
    _tabs.dispose();
    _comment.dispose();
    super.dispose();
  }

  /// Has the engine evaluate the position before the move, which it hasn't looked at yet: the
  /// board steps back to it, waits for a deep enough evaluation, and steps forward again.
  Future<void> _checkWithEngine() async {
    final controller = ref.read(analysisControllerProvider(widget.options).notifier);
    setState(() => _checking = true);
    controller.userPrevious();
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      final root = ref.read(analysisControllerProvider(widget.options)).value?.root;
      final before = root?.branchesOn(widget.path.penultimate).lastOrNull ?? root;
      final eval = before?.eval;
      if (eval != null && eval.depth >= kEngineCheckDepth) break;
    }
    controller.userNext();
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final doneButton = FilledButton(
      key: const ValueKey('review-sheet-done'),
      onPressed: () {
        _saveNote();
        Navigator.of(context).pop(ReviewSheetExit.done);
      },
      child: Text(widget.doneLabel),
    );
    final done = Padding(
      padding: const EdgeInsets.only(top: 16.0),
      child: widget.notAMistake && _hasMove
          ? Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('review-sheet-not-mistake'),
                    onPressed: () => Navigator.of(context).pop(ReviewSheetExit.notAMistake),
                    child: const Text('Not a mistake'),
                  ),
                ),
                const SizedBox(width: 8.0),
                Expanded(child: doneButton),
              ],
            )
          : doneButton,
    );
    if (!_hasMove) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: BottomSheetScrollableContainer(
          padding: const EdgeInsets.all(16.0),
          children: [
            const Text('The game', style: Styles.title),
            ReviewGamePanel(info: info, options: widget.options),
            done,
          ],
        ),
      );
    }
    final ply = widget.ply!;
    final san = widget.san!;
    final review = ref.watch(gameReviewProvider(info.gameId));
    final tags = ref.watch(tagListProvider);
    final selected = review.value?.tagsAt(ply) ?? const ISetConst<String>({});
    final analysis = ref.watch(analysisControllerProvider(widget.options)).value;
    final engineOn =
        analysis?.isEngineAvailable(ref.watch(engineEvaluationPreferencesProvider)) ?? false;
    final judgement = analysis != null ? judgeMove(analysis.root, widget.path) : null;
    // The engine's move stays hidden until the user has reviewed their game (the verdict shows).
    final engineHidden = analysis != null && engineHiddenForReview(ref, analysis);
    final engineSuggests =
        judgement != null &&
        (judgement.verdict == .inaccuracy ||
            judgement.verdict == .mistake ||
            judgement.verdict == .blunder);
    final branch = analysis?.root.branchesOn(widget.path).lastOrNull;
    if (_loadedComment == null && branch != null) {
      _loadedComment = userMoveComment(branch);
      _comment.text = _loadedComment!;
    }
    // Above the keyboard while the note is written.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: BottomSheetScrollableContainer(
        padding: const EdgeInsets.all(16.0),
        children: [
          PlatformTabBar(
            tabs: ['Move ${moveLabel(ply, san)}', 'Game'],
            controller: _tabs,
            inAppBar: false,
            glass: false,
          ),
          if (_tab == ReviewSheetTab.game)
            ReviewGamePanel(info: info, options: widget.options)
          else ...[
            // Knightly's tags on this move (auto tagging), with why: changing them makes them yours.
            for (final tagId in selected)
              if (review.value?.autoAt(ply, tagId) case final note?)
                _Suggestion(
                  text: [
                    'Knightly: ${autoTagLabel(ref.read(tagListProvider.notifier).byId(tagId)?.label ?? tagId, note.theme, nameTactic: ref.watch(autoTagSettingsProvider).nameTactic)}',
                    // A missed tactic's reason names the move: not while the engine is hidden.
                    if (note.reason.isNotEmpty && !(engineHidden && tagId == 'missed_tactic'))
                      note.reason,
                  ].join(' · '),
                ),
            if (widget.verdict != null)
              _Suggestion(
                text:
                    "Lichess's analysis marks this move as a ${widget.verdict!.toLowerCase()}. "
                    'What went wrong?',
              ),
            if (judgement != null)
              _Suggestion(
                isMistake: engineSuggests,
                text: [
                  'Engine: ${verdictLabel(judgement.verdict)}',
                  if (judgement.bestSan != null && !engineHidden) 'best was ${judgement.bestSan}',
                  'depth ${judgement.depth}',
                ].join(' · '),
              )
            else if (engineOn)
              Padding(
                padding: const EdgeInsets.only(top: 12.0),
                child: OutlinedButton.icon(
                  icon: _checking
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.memory),
                  label: Text(_checking ? 'Checking…' : 'Check with engine'),
                  onPressed: _checking ? null : _checkWithEngine,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 12.0),
                child: Text(
                  'Turn the engine on in the bottom bar to have it judge this move.',
                  style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant),
                ),
              ),
            for (final kind in TagKind.values) ...[
              const SizedBox(height: 16.0),
              Text(kind.label, style: Styles.sectionTitle),
              const SizedBox(height: 10.0),
              Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: [
                  for (final tag in tags.where((tag) => tag.kind == kind))
                    FilterChip(
                      key: ValueKey('move-tag-${tag.id}'),
                      label: Text(tag.label),
                      selected: selected.contains(tag.id),
                      onSelected: review.hasValue
                          ? (_) => ref
                                .read(gameReviewProvider(info.gameId).notifier)
                                .toggleTag(ply: ply, san: san, tagId: tag.id, info: info)
                          : null,
                    ),
                ],
              ),
              // What the chosen tags mean, so the choice can be checked.
              for (final tag in tags.where((t) => t.kind == kind && selected.contains(t.id)))
                if (tag.meaning case final meaning?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Text(
                      '${tag.label}: $meaning',
                      key: ValueKey('move-tag-meaning-${tag.id}'),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ColorScheme.of(context).onSurfaceVariant,
                      ),
                    ),
                  ),
            ],
            const SizedBox(height: 16.0),
            TextField(
              key: const ValueKey('move-comment-field'),
              controller: _comment,
              enabled: branch != null,
              minLines: 2,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Note on this move (optional): why it went wrong',
              ),
            ),
            const SizedBox(height: 8.0),
            Row(
              children: [
                Text(
                  '+$kMoveTaggedXp XP per tag',
                  style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant),
                ),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit tags'),
                  onPressed: () => Navigator.of(context).push(TagListScreen.buildRoute()),
                ),
              ],
            ),
          ],
          done,
        ],
      ),
    );
  }
}

/// The depth the engine check waits for in the position before the move.
const kEngineCheckDepth = 14;

/// The Game tab of [TagMoveSheet]: the user's verdict on the whole game (game tags), its tagged
/// moves (tapping one goes to it).
class const ReviewGamePanel({
  required final ReviewedGameInfo info,
  required final AnalysisOptions options,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final value = ref.watch(gameReviewProvider(info.gameId)).value;
    final verdictTags = ref.watch(verdictTagListProvider);
    final verdicts = value?.verdicts ?? const ISetConst<String>({});
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final moveTags = value?.tags ?? const IListConst<MoveTag>([]);
    final kinds = moveTags.map((tag) => tagList.byId(tag.tagId)?.kind).toSet();
    final game = ref.watch(analysisControllerProvider(options)).value?.archivedGame;
    // A hint, never set for the user: a won game with good moves tagged and no mistakes.
    final suggestStrong =
        game?.winner == info.orientation &&
        kinds.contains(TagKind.good) &&
        !kinds.contains(TagKind.mistake) &&
        !verdicts.contains(kStrongGameTagId);
    final plies = {for (final tag in moveTags) tag.ply}.toList()..sort();
    String tagsOf(int ply) => moveTags
        .where((tag) => tag.ply == ply)
        .map((tag) => tagList.byId(tag.tagId)?.label ?? tag.tagId)
        .join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (suggestStrong) ...[
          const SizedBox(height: 12.0),
          Text(
            'Won, no mistakes tagged: a strong game?',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
        for (final kind in VerdictKind.values)
          if (verdictTags.any((tag) => tag.kind == kind)) ...[
            const SizedBox(height: 16.0),
            Text(kind.label, style: Styles.sectionTitle),
            const SizedBox(height: 10.0),
            Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: [
                for (final tag in verdictTags.where((tag) => tag.kind == kind))
                  FilterChip(
                    key: ValueKey('verdict-${tag.id}'),
                    label: Text(tag.label),
                    selected: verdicts.contains(tag.id),
                    onSelected: value != null
                        ? (_) => ref
                              .read(gameReviewProvider(info.gameId).notifier)
                              .toggleVerdict(tagId: tag.id, info: info)
                        : null,
                  ),
              ],
            ),
          ],
        const SizedBox(height: 20.0),
        const Text('Tagged moves', style: Styles.sectionTitle),
        const SizedBox(height: 10.0),
        if (plies.isEmpty)
          Text('No moves tagged yet.', style: TextStyle(color: scheme.onSurfaceVariant))
        else
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final ply in plies)
                ActionChip(
                  label: Text(
                    '${moveLabel(ply, moveTags.firstWhere((tag) => tag.ply == ply).san)} · '
                    '${tagsOf(ply)}',
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    // The n-th node after the first move: the move at [ply].
                    ref
                        .read(analysisControllerProvider(options).notifier)
                        .jumpToNthNodeOnMainline(ply - 1);
                  },
                ),
            ],
          ),
        const SizedBox(height: 16.0),
        AutoTagGameButton(info: info),
        const SizedBox(height: 8.0),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit tags'),
            onPressed: () => Navigator.of(context).push(TagListScreen.buildRoute()),
          ),
        ),
      ],
    );
  }
}

/// A suggestion to tag the move, or the engine's verdict when it's a good one.
class const _Suggestion({required final String text, final bool isMistake = true})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final color = isMistake ? Mono.bad : Mono.good;
    return Padding(
      padding: const EdgeInsets.only(top: 12.0),
      child: Container(
        padding: const EdgeInsets.all(12.0),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: const BorderRadius.all(Radius.circular(12.0)),
        ),
        child: Row(
          children: [
            Icon(isMistake ? Icons.lightbulb_outline : Icons.check_circle, color: color),
            const SizedBox(width: 8.0),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

/// Lets Knightly tag the mistakes of the game [info] (analysing it on the phone first if needed):
/// the user's own tags stay, Knightly's are added to them. Shows how it went once done.
class const AutoTagGameButton({required final ReviewedGameInfo info, super.key})
    extends ConsumerStatefulWidget {
  @override
  ConsumerState<AutoTagGameButton> createState() => _AutoTagGameButtonState();
}

class _AutoTagGameButtonState() extends ConsumerState<AutoTagGameButton> {
  bool _running = false;

  /// What the last run did: the tags Knightly put and the user's kept.
  ({int added, int kept})? _result;

  Future<void> _tag() async {
    final gameId = widget.info.gameId;
    final before = ref.read(gameReviewProvider(gameId)).value;
    final kept = before?.tags.where((tag) => before.autoAt(tag.ply, tag.tagId) == null).length ?? 0;
    setState(() => _running = true);
    final added = await ref.read(autoTaggingProvider).tagGame(gameId);
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = (added: added.length, kept: kept);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5);
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('auto-tag-game'),
          icon: _running
              ? const SizedBox.square(
                  dimension: 16.0,
                  child: CircularProgressIndicator(strokeWidth: 2.0),
                )
              : const Icon(Icons.sell_outlined, size: 18.0),
          label: Text(_running ? 'Analysing and tagging…' : 'Auto-tag this game'),
          onPressed: _running ? null : _tag,
        ),
        const SizedBox(height: 6.0),
        Text(key: const ValueKey('auto-tag-game-result'), switch (result) {
          null when _running => 'Analysing on the phone, if not done yet. You can close this.',
          null => 'Knightly tags the mistakes the analysis finds. Your own tags stay.',
          (added: 0, kept: _) => 'Nothing more to tag: no other mistakes found.',
          (:final added, kept: 0) => '$added ${added == 1 ? 'move' : 'moves'} tagged by Knightly.',
          (:final added, :final kept) =>
            '$added ${added == 1 ? 'move' : 'moves'} tagged by Knightly · your $kept kept.',
        }, style: muted),
      ],
    );
  }
}

/// Knightly: Auto-tag in the analysis board's bottom bar, on the user's own game [gameId], where
/// the engine switch was. Its badge counts the moves the analysis flagged that have no tag yet.
/// Tapping tags them (the game is analysed on the phone first if it hasn't been), without
/// replacing the user's own tags, and says what was done. It turns while the game is tagged, and is
/// off once it's tagged. Not shown when Knightly tags the user's games: the computer analysis tags
/// the game then.
class const AutoTagBarButton({required final GameId gameId, super.key}) extends ConsumerWidget {
  Future<void> _tag(BuildContext context, WidgetRef ref) async {
    final presenter = SnackBarPresenter.of(context);
    final before = ref.read(gameReviewProvider(gameId)).value;
    final kept = before?.tags.where((tag) => before.autoAt(tag.ply, tag.tagId) == null).length ?? 0;
    // The board may be closed before it's done.
    final container = ProviderScope.containerOf(context, listen: false);
    presenter.show('Tagging the game…');
    final added = (await container.read(autoTaggingProvider).tagGame(gameId)).length;
    container.invalidate(movesToTagProvider);
    if (!presenter.mounted) return;
    final moves = '$added ${added == 1 ? 'move' : 'moves'}';
    presenter.show(switch ((added, kept)) {
      (0, _) => 'Nothing more to tag: no other mistakes found.',
      (_, 0) => '$moves tagged by Knightly.',
      _ => '$moves tagged by Knightly · your $kept kept.',
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(taggingGamesProvider.select((games) => games.contains(gameId)));
    final tagged = ref.watch(isGameAutoTaggedProvider(gameId)).value ?? false;
    final toTag = [
      for (final card in ref.watch(movesToTagProvider).value ?? const IListConst<TrainingCard>([]))
        if (mistakeCardMove(card)?.gameId == gameId.value) card,
    ].length;
    return BottomBarButton(
      key: const ValueKey('auto-tag-bar'),
      label: tagged ? 'Tagged' : 'Auto-tag',
      icon: Icons.memory,
      iconWidget: running
          ? const SizedBox.square(
              dimension: 20.0,
              child: CircularProgressIndicator(strokeWidth: 2.0),
            )
          : null,
      badgeLabel: !running && !tagged && toTag > 0 ? '$toTag' : null,
      onTap: running || tagged ? null : () => _tag(context, ref),
    );
  }
}
