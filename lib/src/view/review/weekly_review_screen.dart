import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/weekly_plan.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/pattern_screen.dart';
import 'package:lichess_mobile/src/view/review/review_widgets.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

/// The steps of the weekly review; the last three are the parts of step 6, Next week.
///
/// [name] is in the app bar ("1 of 6 · Look back"), [next] on the button leading to the step
/// ("Next: review games").
enum _Step(final int number, final String name, final String next) {
  week(1, 'Look back', 'look back'),
  games(2, 'Review games', 'review games'),
  tag(3, 'Tag the rest', 'tag the rest'),
  redo(4, 'Redo', 'redo your mistakes'),
  patterns(5, 'What came back', 'what came back'),
  focus(6, 'Next week · 1 of 3', 'next week'),
  rule(6, 'Next week · 2 of 3', 'your rule'),
  plan(6, 'Next week · 3 of 3', 'your plan'),
}

/// "One", "Two"... up to ten, then the number.
String _numberWord(int n) => switch (n) {
  0 => 'No',
  1 => 'One',
  2 => 'Two',
  3 => 'Three',
  4 => 'Four',
  5 => 'Five',
  6 => 'Six',
  7 => 'Seven',
  8 => 'Eight',
  9 => 'Nine',
  10 => 'Ten',
  _ => '$n',
};

/// [value] with one decimal at most: "3", "2.5".
String _usual(double value) => value.toStringAsFixed(value % 1 == 0 ? 0 : 1);

/// Where this week stands in the last 8 ([series], this week last): "the fewest in 8 weeks", "the
/// most in 8 weeks", or null.
String? _inEightWeeks(IList<int> series) {
  if (series.length < 2) return null;
  final week = series.last;
  final before = series.take(series.length - 1);
  if (week < before.reduce((a, b) => a < b ? a : b)) return 'the fewest in ${series.length} weeks';
  if (week > before.reduce((a, b) => a > b ? a : b)) return 'the most in ${series.length} weeks';
  return null;
}

/// The weekly review: six short steps through the week (what came of last week's focus and plan,
/// the games that need a look, the flagged moves left to tag, the mistakes to redo, the patterns
/// that came back), then a focus, a rule and a plan for the next week, chosen by the user.
class const WeeklyReviewScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const WeeklyReviewScreen());

  @override
  ConsumerState<WeeklyReviewScreen> createState() => _WeeklyReviewScreenState();
}

class _WeeklyReviewScreenState() extends ConsumerState<WeeklyReviewScreen> {
  _Step _step = _Step.week;
  RuleKept? _ruleKept;

  /// The games picked to review; null for Knightly's picks.
  ISet<String>? _picks;

  /// The positions redone in step 4, by card.
  Map<String, ({String cardId, bool right, bool sameMove})> _redo = const {};

  String? _focus;
  bool _focusSet = false;

  /// The rule chosen: one of the options, or [_ownRule] when null and [_writing].
  String? _rule;
  bool _ruleSet = false;
  bool _writing = false;
  final _ownRule = TextEditingController();

  int? _puzzlesPerDay = kDefaultWeeklyPlan.puzzlesPerDay;
  ISet<int> _redoDays = kDefaultWeeklyPlan.redoDays;
  bool _checkIn = kDefaultWeeklyPlan.checkIn;
  bool _ruleAtStart = kDefaultWeeklyPlan.ruleAtStart;
  bool _finishing = false;

  @override
  void dispose() {
    _ownRule.dispose();
    super.dispose();
  }

  /// The tags Knightly put this week (auto tagging), to look over in Tag the rest: each with its
  /// game, the move (the number of moves up to it), the tag and what Knightly said.
  List<({WeekGame game, int ply, String tagId, AutoTagNote note})> _autoTags(
    WeeklyReviewData data,
  ) {
    final notes = ref.read(autoTagNotesProvider).value;
    final reviewed = ref.read(reviewedGamesProvider).value;
    if (notes == null || notes.isEmpty || reviewed == null) return const [];
    final byId = {for (final game in data.games) game.id.value: game};
    return [
      for (final game in reviewed)
        if (byId[game.info.gameId.value] case final week?)
          for (final tag in game.tags)
            if (notes[autoNoteKey(game.info.gameId.value, tag.ply, tag.tagId)] case final note?)
              (game: week, ply: tag.ply, tagId: tag.tagId, note: note),
    ];
  }

  /// The steps with something in them: Tag the rest and Redo are left out when empty.
  List<_Step> _steps(WeeklyReviewData data) => [
    for (final step in _Step.values)
      if (switch (step) {
        _Step.tag => data.toTag > 0 || _autoTags(data).isNotEmpty,
        _Step.redo => data.cardIds.isNotEmpty,
        _ => true,
      })
        step,
  ];

  List<WeekGame> _picked(WeeklyReviewData data) => _picks == null
      ? data.toReview.toList()
      : [
          for (final g in data.games)
            if (_picks!.contains(g.id.value)) g,
        ];

  Future<void> _finish(WeeklyReviewData data) async {
    setState(() => _finishing = true);
    try {
      await ref
          .read(weeklyReviewActionsProvider)
          .finish(
            weekKey: data.weekKey,
            focusTag: _focus,
            rule: _writing ? _ownRule.text : _rule,
            ruleKept: _ruleKept,
            plan: (
              puzzlesPerDay: _puzzlesPerDay,
              redoDays: _redoDays,
              checkIn: _checkIn,
              ruleAtStart: _ruleAtStart,
            ),
            summary: (
              gamesReviewed: _picked(data).where((g) => g.reviewed).length,
              cardsDone: _redo.length,
              cardsRight: _redo.values.where((r) => r.right).length,
              tagged: [
                ...data.focusOptions,
                ...data.goodOptions,
              ].fold(0, (sum, option) => sum + option.thisWeek),
            ),
          );
    } catch (e) {
      // Not silently: the button would do nothing.
      if (!mounted) return;
      showSnackBar(context, 'Could not save your review: $e', type: .error);
      setState(() => _finishing = false);
    }
    // Saved: the button stays on "Saving…" until the week, reloaded (its games from lichess),
    // shows it done.
  }

  /// Goes to [step]; the first time on Redo, its positions open right away.
  void _goTo(_Step step, WeeklyReviewData data, List<_Step> steps) {
    setState(() => _step = step);
    if (step == _Step.redo && _redo.isEmpty) _startRedo(data, steps, data.cardIds);
  }

  /// Opens the positions [ids] to redo, in the one review flow: the same wrong-move answer, clock,
  /// retries and summary as every review.
  void _startRedo(WeeklyReviewData data, List<_Step> steps, IList<String> ids) {
    Navigator.of(context).pushHidingTabBar(
      TrainingSessionScreen.buildRoute(
        cardIds: ids,
        title: 'Weekly review',
        label: 'Weekly review · ${_Step.redo.number} of ${_stepCount(steps)}',
        onAnswered: (result) {
          if (mounted) setState(() => _redo = {..._redo, result.cardId: result});
        },
      ),
    );
  }

  int _stepCount(List<_Step> steps) => steps.map((s) => s.number).toSet().length;

  /// The number shown for [step] in the app bar: its place among the steps shown.
  int _stepNumber(_Step step, List<_Step> steps) =>
      steps.map((s) => s.number).toSet().toList().indexOf(step.number) + 1;

  /// The redo results by the tag of their move: (tag id or '', right, done, the same move again).
  Map<String, ({int right, int done, int same})> _redoByTag(
    WeeklyReviewData data,
    IList<ReviewedGame> reviewed,
  ) {
    final tagOf = <String, String>{
      for (final g in reviewed)
        for (final tag in g.tags) '${g.info.gameId.value}:${tag.ply}': tag.tagId,
    };
    final byTag = <String, ({int right, int done, int same})>{};
    for (final MapEntry(key: id, value: result) in _redo.entries) {
      final parts = id.split(':');
      final ply = parts.length == 3 ? int.tryParse(parts[2]) : null;
      final tag = ply == null ? '' : tagOf['${parts[1]}:${ply + 1}'] ?? '';
      final was = byTag[tag] ?? (right: 0, done: 0, same: 0);
      byTag[tag] = (
        right: was.right + (result.right ? 1 : 0),
        done: was.done + 1,
        same: was.same + (result.sameMove ? 1 : 0),
      );
    }
    return byTag;
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(weeklyReviewProvider);
    // Knightly's tags of the week (auto tagging), for Tag the rest.
    ref.watch(autoTagNotesProvider);
    ref.watch(reviewedGamesProvider);
    final steps = switch (data) {
      AsyncValue(value: final value?) => _steps(value),
      _ => _Step.values.toList(),
    };
    final index = steps.indexOf(_step).clamp(0, steps.length - 1);
    final done = data.value?.done != null;
    final first = index == 0 || done || data.value == null;
    return PopScope(
      // Back goes to the step before.
      canPop: first,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step = steps[index - 1]);
      },
      child: PlatformScaffold(
        appBar: PlatformAppBar(
          borderless: true,
          // Done: the close button on the right, as the review is over.
          automaticallyImplyLeading: !done,
          leading: done
              ? null
              : first
              ? IconButton(
                  key: const ValueKey('weekly-close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                )
              : IconButton(
                  key: const ValueKey('weekly-back'),
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => setState(() => _step = steps[index - 1]),
                ),
          actions: [
            if (done)
              IconButton(
                key: const ValueKey('weekly-close'),
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            if (data.value != null && !done)
              ReviewStepLabel(
                '${_stepNumber(_step, steps)} of ${_stepCount(steps)} · ${_step.name}',
              ),
          ],
        ),
        // While it reloads (after Finish), the week stays on screen rather than a spinner.
        body: switch (data) {
          AsyncValue(value: final value?) when value.done != null => _Done(data: value),
          AsyncValue(value: final value?) => _body(context, value, steps),
          AsyncData() => const Center(child: Text('Sign in for your weekly review.')),
          AsyncError() => const Center(child: Text('Could not load your week.')),
          _ => const Center(child: CircularProgressIndicator.adaptive()),
        },
      ),
    );
  }

  Widget _body(BuildContext context, WeeklyReviewData data, List<_Step> steps) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    // The choices start from last week's.
    if (!_focusSet) {
      _focus = data.previous?.focusTag ?? data.focusOptions.firstOrNull?.tagId;
      _focusSet = true;
    }
    if (!_ruleSet) {
      _rule = data.rule;
      _ruleSet = true;
    }
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    String label(String id) => tagList.byId(id)?.label ?? id;
    final reviewed = ref.watch(reviewedGamesProvider).value ?? const IListConst<ReviewedGame>([]);
    final index = steps.indexOf(_step).clamp(0, steps.length - 1);
    final nextStep = index + 1 < steps.length ? steps[index + 1] : null;
    final picked = _picked(data);
    final previousFocus = data.previous?.focusTag;
    void next() => _goTo(nextStep!, data, steps);
    final nextButton = nextStep == null
        ? null
        : BlockButton(
            key: const ValueKey('weekly-next'),
            label: 'Next: ${nextStep.next}',
            onPressed: next,
          );

    final content = switch (_step) {
      _Step.week => [
        const ReviewTitle('Your week.'),
        StatStrip(
          valueSize: 30,
          dividers: true,
          stats: [
            (value: '${data.games.length}', label: 'games'),
            (
              value:
                  '${data.games.where((g) => g.result == GameResult.win).length}–'
                  '${data.games.where((g) => g.result == GameResult.draw).length}–'
                  '${data.games.where((g) => g.result == GameResult.loss).length}',
              label: 'won · drawn · lost',
            ),
            (value: '${data.activeDays}', label: 'days played'),
          ],
        ),
        if (previousFocus case final focus?) ...[
          const SizedBox(height: 20.0),
          ListSectionHeader(title: const Text("Last week's focus"), trailing: Text(label(focus))),
          const SizedBox(height: 4.0),
          Row(
            children: [
              Text(
                '${data.focusCounts?.thisWeek ?? 0}',
                key: const ValueKey('focus-this-week'),
                style: TextStyle(
                  fontFamily: Mono.serif,
                  fontSize: 54,
                  height: 1.0,
                  fontWeight: FontWeight.w500,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: data.focusCounts?.thisWeek == 1 ? 'time this week' : 'times this week',
                    children: [
                      if ([
                            if (data.focusUsual case final u?) 'usually ${_usual(u)}',
                            ?_inEightWeeks(data.focusSeries),
                          ].join(' · ')
                          case final facts when facts.isNotEmpty)
                        TextSpan(
                          text: '\n$facts',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                  style: TextStyle(fontSize: 13, height: 1.35, color: scheme.onSurface),
                ),
              ),
            ],
          ),
          if (data.focusSeries.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 10.0),
              child: SizedBox(
                height: 36.0,
                child: Sparkline(values: data.focusSeries, lastDot: scheme.primary),
              ),
            ),
          if (data.focusCase case final c?)
            MonoRow(
              key: const ValueKey('focus-case'),
              leading: MoveThumbnail(
                gameId: c.gameId,
                ply: c.ply,
                orientation: c.ply.isOdd ? .white : .black,
              ),
              title: (data.focusCounts?.thisWeek ?? 0) > 1
                  ? 'The latest this week'
                  : 'The one this week',
              subtitle:
                  'vs ${c.opponent} · ${DateFormat.EEEE().format(c.playedAt)} · '
                  'move ${(c.ply + 1) ~/ 2}',
              trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
              divider: false,
              // On the analysis board, at the move.
              onTap: () => Navigator.of(context).pushHidingTabBar(
                AnalysisScreen.buildRoute(
                  AnalysisOptions.archivedGame(
                    orientation: c.ply.isOdd ? .white : .black,
                    gameId: c.gameId,
                    initialMoveCursor: c.ply,
                  ),
                ),
              ),
            ),
        ],
        if (data.planProgress case final progress?) ...[
          const SizedBox(height: 20.0),
          const ListSectionHeader(title: Text('Your plan'), trailing: Text('tracked by Knightly')),
          if (progress.redoPlanned > 0)
            MonoRow(
              leading: MonoCheck(switch (progress.redoDone) {
                0 => MonoCheckState.off,
                final n when n >= progress.redoPlanned => MonoCheckState.on,
                _ => MonoCheckState.part,
              }),
              title: previousFocus == null
                  ? 'Redo your positions'
                  : 'Redo ${label(previousFocus)} positions',
              subtitle: '${progress.redoDone} of ${progress.redoPlanned} sessions',
              done: progress.redoDone >= progress.redoPlanned,
            ),
          if (progress.puzzleTarget case final target?)
            MonoRow(
              leading: MonoCheck(switch (progress.puzzles) {
                0 => MonoCheckState.off,
                final n when n >= target => MonoCheckState.on,
                _ => MonoCheckState.part,
              }),
              title: [
                if (previousFocus != null) '${label(previousFocus)} puzzles' else 'Puzzles',
                '${target ~/ 7} a day',
              ].join(' · '),
              subtitle: '${progress.puzzles} of $target',
              done: progress.puzzles >= target,
              trailing: Text(
                '${(100 * progress.puzzles / target).clamp(0, 100).round()} %',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              divider: false,
            ),
        ],
        if (data.rule case final rule?) ...[
          const SizedBox(height: 20.0),
          ListSectionHeader(title: const Text('Your rule'), trailing: Text(rule)),
          Padding(
            padding: const EdgeInsets.only(top: 6.0, bottom: 10.0),
            child: Text(
              data.previous?.plan?.ruleAtStart ?? true
                  ? 'Did you follow it? You saw it before ${data.games.length} '
                        '${data.games.length == 1 ? 'game' : 'games'}.'
                  : 'Did you follow it?',
              style: muted,
            ),
          ),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final kept in RuleKept.values)
                MonoChip(
                  key: ValueKey('rule-kept-${kept.name}'),
                  label: kept.label,
                  selected: _ruleKept == kept,
                  onTap: () => setState(() => _ruleKept = kept),
                ),
            ],
          ),
        ],
        if (data.previous == null) ...[
          const SizedBox(height: 20.0),
          const ListSectionHeader(title: Text('Your first review')),
          Padding(
            padding: const EdgeInsets.only(top: 6.0),
            child: Text(
              'Each week: look at the games that need it, tag what the analysis flagged, redo '
              'your mistakes, see what came back, then choose one thing to work on next week, '
              'with a rule and a plan.',
              style: muted,
            ),
          ),
        ],
        const SizedBox(height: 22.0),
        ?nextButton,
      ],
      _Step.games => () {
        final reviewedCount = picked.where((g) => g.reviewed).length;
        final left = picked.length - reviewedCount;
        return [
          ReviewTitle(
            picked.length == 1 ? 'One game.' : '${_numberWord(picked.length)} games.',
            lead: picked.isEmpty
                ? 'No games this week.'
                : _picks == null
                ? 'Go through each to the end and tag what matters. Picked from your '
                      '${data.games.length}, not reviewed yet.'
                : 'Go through each to the end and tag what matters.',
          ),
          for (final game in picked)
            if (game.reviewed)
              MonoRow(
                key: ValueKey('week-game-${game.id.value}'),
                leading: const MonoCheck(MonoCheckState.accent),
                title: 'vs ${game.opponent} · ${weekGameResult(game)}',
                subtitle: [
                  'Reviewed to the end',
                  if (reviewed.where((g) => g.info.gameId == game.id).firstOrNull?.tags.length
                      case final n? when n > 0)
                    '$n ${n == 1 ? 'move' : 'moves'} tagged',
                ].join(' · '),
                done: true,
              )
            else
              MonoRow(
                key: ValueKey('week-game-${game.id.value}'),
                leading: game.lastFen == null
                    ? const SizedBox.square(dimension: 48.0)
                    : BoardThumbnail(
                        size: 48.0,
                        orientation: game.side,
                        fen: game.lastFen!,
                        lastMove: game.lastMove,
                        animationDuration: Duration.zero,
                      ),
                title: 'vs ${game.opponent} · ${weekGameResult(game)}',
                subtitle: game.timeControl.isEmpty ? null : game.timeControl,
                emphasis: weekGameWhy(game),
                trailing: const MonoRowAction('Review'),
                onTap: () async {
                  await Navigator.of(context).pushHidingTabBar(
                    AnalysisScreen.buildRoute(
                      AnalysisOptions.archivedGame(orientation: game.side, gameId: game.id),
                    ),
                  );
                  ref.invalidate(weeklyReviewProvider);
                },
              ),
          if (data.games.isNotEmpty) ...[
            const SizedBox(height: 20.0),
            const ListSectionHeader(title: Text('Why these')),
            Padding(
              padding: const EdgeInsets.only(top: 6.0),
              child: Text(
                'Losses with flagged moves first, then the games you won or drew with flagged '
                'moves. A lucky win teaches as much as a loss.',
                style: muted.copyWith(fontSize: 12.5, height: 1.45),
              ),
            ),
            Container(
              margin: const EdgeInsets.only(top: 10.0),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: MonoRow(
                key: const ValueKey('choose-games'),
                leading: Icon(Icons.edit_outlined, size: 18, color: scheme.onSurface),
                title: 'Choose other games',
                subtitle: 'All ${data.games.length} from this week',
                trailing: Icon(Icons.chevron_right, size: 18, color: scheme.outline),
                onTap: () => _chooseGames(data, picked),
              ),
            ),
          ],
          const SizedBox(height: 16.0),
          if (nextStep != null)
            if (reviewedCount == 0)
              BlockButton(
                key: const ValueKey('weekly-next'),
                label: 'Skip this step',
                kind: BlockButtonKind.outlined,
                onPressed: next,
              )
            else ...[
              ?nextButton,
              if (left > 0) ...[
                const SizedBox(height: 4.0),
                BlockButton(
                  label: left == 1
                      ? 'Do the other one later'
                      : 'Do the other ${_numberWord(left).toLowerCase()} later',
                  kind: BlockButtonKind.text,
                  onPressed: next,
                ),
              ],
            ],
        ];
      }(),
      _Step.tag => [
        if (data.toTag > 0) ...[
          ReviewTitle(
            data.toTag == 1 ? 'One move to tag.' : '${_numberWord(data.toTag)} moves to tag.',
            lead:
                "The analysis flagged moves you haven't tagged, and an untagged move never "
                'reaches a pattern. One at a time: what went wrong? The best move stays hidden, '
                'since these positions come back in the next step.',
          ),
          const SizedBox(height: 16.0),
          BlockButton(
            key: const ValueKey('tag-the-rest'),
            label: 'Tag ${data.toTag} ${data.toTag == 1 ? 'move' : 'moves'}',
            onPressed: () async {
              await openMovesToTag(
                context,
                ref,
                gameIds: {for (final g in data.games) g.id.value}.toISet(),
              );
              ref.invalidate(weeklyReviewProvider);
            },
          ),
        ],
        // Knightly's tags of the week (auto tagging): to look over, and change if wrong.
        if (_autoTags(data) case final autoTags when autoTags.isNotEmpty) ...[
          if (data.toTag > 0) const SizedBox(height: 24.0),
          ReviewTitle(
            data.toTag > 0 ? 'And Knightly tagged ${autoTags.length}.' : 'Tagged for you.',
            key: const ValueKey('auto-tagged'),
            lead:
                '${_numberWord(autoTags.length)} ${autoTags.length == 1 ? 'move' : 'moves'}, '
                'tagged as the games were analysed. Tap one to see it or change it.',
          ),
          for (final tag in autoTags)
            MonoRow(
              key: ValueKey('auto-tag-${tag.game.id}-${tag.ply}-${tag.tagId}'),
              title: autoTagLabel(
                label(tag.tagId),
                tag.note.theme,
                nameTactic: ref.watch(autoTagSettingsProvider).nameTactic,
              ),
              subtitle: [
                'vs ${tag.game.opponent} · move ${(tag.ply + 1) ~/ 2}',
                // A missed tactic's reason names the move to find: it comes back in the next step.
                if (tag.tagId != 'missed_tactic') tag.note.reason,
              ].join(' · '),
              onTap: () => Navigator.of(context).pushHidingTabBar(
                AnalysisScreen.buildRoute(
                  AnalysisOptions.archivedGame(
                    orientation: tag.game.side,
                    gameId: tag.game.id,
                    initialMoveCursor: tag.ply,
                  ),
                ),
              ),
            ),
        ],
        if (nextStep != null) ...[
          const SizedBox(height: 8.0),
          BlockButton(
            key: const ValueKey('weekly-next'),
            label: nextStep == _Step.redo ? 'Next: redo your mistakes' : 'Skip this step',
            kind: nextStep == _Step.redo ? BlockButtonKind.filled : BlockButtonKind.outlined,
            onPressed: next,
          ),
        ],
      ],
      _Step.redo => () {
        final right = _redo.values.where((r) => r.right).length;
        final missed = _redo.length - right;
        final left = data.cardIds.where((id) => !_redo.containsKey(id)).toIList();
        return [
          if (_redo.isEmpty)
            ReviewTitle(
              data.cardIds.length == 1
                  ? 'One position.'
                  : '${_numberWord(data.cardIds.length)} positions.',
              lead:
                  "The week's mistakes, to find the move in. Your tag and note show once you've "
                  'answered.',
            )
          else
            ReviewTitle(
              '$right of ${_redo.length} solved.',
              key: const ValueKey('redo-result'),
              lead: switch (missed) {
                0 => 'All found the first time.',
                1 => 'The one you missed comes back in Training tomorrow.',
                _ =>
                  'The ${_numberWord(missed).toLowerCase()} you missed come back in Training '
                      'tomorrow.',
              },
            ),
          for (final MapEntry(key: tag, value: count) in _redoByTag(data, reviewed).entries)
            MonoRow(
              leading: MonoCheck(
                count.right == count.done ? MonoCheckState.accent : MonoCheckState.off,
              ),
              title: tag.isEmpty ? 'Not tagged' : label(tag),
              subtitle: [
                '${count.right} of ${count.done}',
                if (count.same > 0) 'the same move again',
              ].join(' · '),
            ),
          const SizedBox(height: 22.0),
          if (left.isNotEmpty)
            BlockButton(
              key: const ValueKey('redo-week-mistakes'),
              label: _redo.isEmpty
                  ? 'Start'
                  : 'Redo the other ${left.length} ${left.length == 1 ? 'position' : 'positions'}',
              kind: _redo.isEmpty ? BlockButtonKind.filled : BlockButtonKind.outlined,
              onPressed: () => _startRedo(data, steps, left),
            ),
          if (nextStep != null) ...[
            const SizedBox(height: 8.0),
            if (_redo.isEmpty)
              BlockButton(
                key: const ValueKey('weekly-next'),
                label: 'Skip this step',
                kind: BlockButtonKind.text,
                onPressed: next,
              )
            else
              ?nextButton,
          ],
        ];
      }(),
      _Step.patterns => () {
        final mistakes = [
          for (final option in data.focusOptions)
            if (option.thisWeek > 0 || option.tagId == previousFocus) option,
        ];
        final good = data.goodOptions.where((o) => o.thisWeek > 0).toList();
        final scale = [
          for (final o in mistakes) ...[o.thisWeek.toDouble(), o.usual],
        ].fold(1.0, (a, b) => a > b ? a : b);
        final redoByTag = _redoByTag(data, reviewed);
        return [
          const ReviewTitle(
            'What came back.',
            lead: 'Your tags this week, against your usual week.',
          ),
          const SizedBox(height: 8.0),
          const ListSectionHeader(title: Text('Mistakes'), trailing: Text('this week · usual')),
          if (mistakes.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text('No mistakes tagged this week.', style: muted),
            ),
          for (final option in mistakes)
            () {
              final isFocus = option.tagId == previousFocus;
              final redo = redoByTag[option.tagId];
              return MonoRow(
                key: ValueKey('week-pattern-${option.tagId}'),
                title: label(option.tagId),
                badge: isFocus ? const MonoBadge('Focus') : null,
                subtitle: [
                  if (data.games.isNotEmpty) 'In ${option.games} of ${data.games.length} games',
                  if (option.phase case final phase? when option.thisWeek > 1)
                    'Mostly ${phase.label.toLowerCase()}'
                  else if (option.phase case final phase?)
                    phase.label,
                  if (redo != null) 'redo ${redo.right} of ${redo.done}',
                  if (isFocus)
                    if (_inEightWeeks(data.focusSeries) case final fact?)
                      '${fact[0].toUpperCase()}${fact.substring(1)}',
                ].join(' · '),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TagWeekBar(
                      thisWeek: option.thisWeek,
                      usual: option.usual,
                      scale: scale,
                      accent: isFocus,
                    ),
                    const SizedBox(width: 14.0),
                    _ThisWeekUsual(thisWeek: option.thisWeek, usual: option.usual, accent: isFocus),
                  ],
                ),
                onTap: () => Navigator.of(context).push(
                  PatternScreen.buildRoute(
                    option.tagId,
                    range: data.window,
                    usual: option.usual,
                    redone: {
                      for (final r in _redo.values)
                        if (r.cardId.split(':') case [_, final game, final ply])
                          '$game:${(int.tryParse(ply) ?? -2) + 1}': r.right,
                    }.lock,
                  ),
                ),
              );
            }(),
          if (good.isNotEmpty) ...[
            const SizedBox(height: 20.0),
            const ListSectionHeader(title: Text('Going well')),
            for (final option in good)
              MonoRow(
                key: ValueKey('week-pattern-${option.tagId}'),
                title: label(option.tagId),
                subtitle: [
                  '${option.thisWeek} this week',
                  if (data.games.isNotEmpty) inGamesOf(option.games, data.games.length),
                ].join(' '),
                trailing: _ThisWeekUsual(thisWeek: option.thisWeek, usual: option.usual),
                onTap: () => Navigator.of(context).push(
                  PatternScreen.buildRoute(option.tagId, range: data.window, usual: option.usual),
                ),
              ),
          ],
          const SizedBox(height: 20.0),
          ?nextButton,
        ];
      }(),
      _Step.focus => [
        const ReviewTitle(
          'One focus.',
          lead:
              'What do you want to see less of next week? You choose; the evidence is in the '
              'step before.',
        ),
        if (data.focusOptions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Text(
              'No mistakes tagged lately: tag a few moves first, then choose.',
              style: muted,
            ),
          ),
        for (final option in data.focusOptions)
          MonoRow(
            key: ValueKey('focus-${option.tagId}'),
            leading: MonoCheck(_focus == option.tagId ? MonoCheckState.accent : MonoCheckState.off),
            title: label(option.tagId),
            subtitle: [
              if (option.tagId == previousFocus) 'Keep it',
              '${option.thisWeek} · usually ${_usual(option.usual)}',
              if (option.phase case final phase?) 'mostly ${phase.label.toLowerCase()}',
            ].join(' · '),
            onTap: () => setState(() => _focus = option.tagId),
          ),
        if (previousFocus != null && _focus != previousFocus)
          Padding(
            padding: const EdgeInsets.only(top: 10.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 14, color: scheme.onSurfaceVariant),
                const SizedBox(width: 8.0),
                Expanded(
                  child: Text(
                    '${label(previousFocus)} stays tracked in Insights after you move on: if it '
                    'comes back, step 1 will say so.',
                    style: TextStyle(fontSize: 12, height: 1.4, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 20.0),
        ?nextButton,
      ],
      _Step.rule => [
        const ReviewTitle(
          'One rule.',
          lead: 'A short habit, shown before each game. Asked about next Saturday.',
        ),
        if (kRuleSuggestions[_focus] case final suggestion? when suggestion != data.rule) ...[
          const SizedBox(height: 8.0),
          ListSectionHeader(title: Text('For ${label(_focus!)}')),
          MonoRow(
            key: const ValueKey('suggested-rule'),
            leading: MonoCheck(
              !_writing && _rule == suggestion ? MonoCheckState.accent : MonoCheckState.off,
            ),
            title: suggestion,
            subtitle: 'A common habit for this pattern',
            divider: false,
            onTap: () => setState(() {
              _writing = false;
              _rule = suggestion;
            }),
          ),
        ],
        if (data.rule case final rule?) ...[
          const SizedBox(height: 8.0),
          const ListSectionHeader(title: Text("Last week's")),
          MonoRow(
            leading: MonoCheck(
              !_writing && _rule == rule ? MonoCheckState.accent : MonoCheckState.off,
            ),
            title: rule,
            subtitle: _ruleKept == null ? null : 'You said: ${_ruleKept!.label}',
            onTap: () => setState(() {
              _writing = false;
              _rule = rule;
            }),
          ),
        ],
        MonoRow(
          key: const ValueKey('write-rule'),
          leading: _writing
              ? const MonoCheck(MonoCheckState.accent)
              : Icon(Icons.add, size: 18, color: scheme.onSurface),
          title: 'Write a rule',
          divider: false,
          onTap: () => setState(() => _writing = true),
        ),
        if (_writing)
          TextField(
            key: const ValueKey('own-rule'),
            controller: _ownRule,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              border: OutlineInputBorder(borderRadius: Mono.radius),
              hintText: 'e.g. Check every capture',
            ),
          ),
        const SizedBox(height: 18.0),
        ?nextButton,
      ],
      _Step.plan => [
        ReviewTitle(
          'The plan.',
          lead: _focus == null
              ? 'Practice for the week. Knightly tracks it; next Saturday shows how it went.'
              : 'Practice for ${label(_focus!)}. Knightly tracks it; next Saturday shows how it '
                    'went.',
        ),
        MonoRow(
          key: const ValueKey('plan-puzzles'),
          title: switch (kTagPuzzleThemes[_focus]) {
            final themes? when themes.isNotEmpty =>
              'Puzzles: ${themes.map((t) => t.l10n(context.l10n).name).join(', ')}',
            _ => 'Puzzles',
          },
          subtitle: 'Shown in Today',
          divider: _puzzlesPerDay == null,
          trailing: Switch.adaptive(
            value: _puzzlesPerDay != null,
            onChanged: (on) => setState(() => _puzzlesPerDay = on ? 10 : null),
          ),
          onTap: () => setState(() => _puzzlesPerDay = _puzzlesPerDay == null ? 10 : null),
        ),
        if (_puzzlesPerDay != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10.0),
            child: Wrap(
              spacing: 8.0,
              children: [
                for (final n in kPlanPuzzleChoices)
                  MonoChip(
                    label: '$n a day',
                    small: true,
                    selected: _puzzlesPerDay == n,
                    onTap: () => setState(() => _puzzlesPerDay = n),
                  ),
              ],
            ),
          ),
        MonoRow(
          key: const ValueKey('plan-redo'),
          title: _focus == null ? 'Redo your positions' : 'Redo your ${label(_focus!)} positions',
          subtitle: 'On the days you pick, in Today',
          divider: _redoDays.isEmpty,
          trailing: Switch.adaptive(
            value: _redoDays.isNotEmpty,
            onChanged: (on) =>
                setState(() => _redoDays = on ? kDefaultWeeklyPlan.redoDays : const ISetConst({})),
          ),
          onTap: () => setState(
            () => _redoDays = _redoDays.isEmpty ? kDefaultWeeklyPlan.redoDays : const ISetConst({}),
          ),
        ),
        if (_redoDays.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10.0),
            child: Row(
              children: [
                for (var day = 1; day <= 7; day++) ...[
                  if (day > 1) const SizedBox(width: 6.0),
                  Semantics(
                    button: true,
                    selected: _redoDays.contains(day),
                    child: InkWell(
                      key: ValueKey('redo-day-$day'),
                      customBorder: const CircleBorder(),
                      onTap: () => setState(
                        () => _redoDays = _redoDays.contains(day)
                            ? _redoDays.remove(day)
                            : _redoDays.add(day),
                      ),
                      child: Container(
                        width: 32.0,
                        height: 32.0,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _redoDays.contains(day) ? scheme.onSurface : null,
                          border: Border.all(
                            color: _redoDays.contains(day) ? scheme.onSurface : scheme.outline,
                          ),
                        ),
                        child: Text(
                          kWeekdayInitials[day - 1],
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _redoDays.contains(day) ? scheme.surface : scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        MonoRow(
          key: const ValueKey('plan-check-in'),
          title: 'Midweek check-in',
          subtitle: 'Wednesday evening: your focus so far',
          trailing: Switch.adaptive(
            value: _checkIn,
            onChanged: (on) => setState(() => _checkIn = on),
          ),
          onTap: () => setState(() => _checkIn = !_checkIn),
        ),
        MonoRow(
          key: const ValueKey('plan-rule-at-start'),
          title: 'Show the rule before each game',
          divider: false,
          trailing: Switch.adaptive(
            value: _ruleAtStart,
            onChanged: (on) => setState(() => _ruleAtStart = on),
          ),
          onTap: () => setState(() => _ruleAtStart = !_ruleAtStart),
        ),
        const SizedBox(height: 20.0),
        BlockButton(
          key: const ValueKey('weekly-finish'),
          label: _finishing ? 'Saving…' : 'Finish review · +$kWeeklyReviewXp XP',
          onPressed: _finishing ? null : () => _finish(data),
        ),
      ],
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 2.0, 16.0, 28.0).add(MediaQuery.paddingOf(context)),
      children: [
        ReviewProgress(step: _step.number),
        const SizedBox(height: 14.0),
        ...content,
      ],
    );
  }

  Future<void> _chooseGames(WeeklyReviewData data, List<WeekGame> picked) async {
    final result = await Navigator.of(context)
        .push(_ChooseGamesScreen.buildRoute(data.games, {for (final g in picked) g.id.value}.lock));
    if (result != null && mounted) setState(() => _picks = result);
  }
}

/// A tag's moves this week over its usual week, at the end of a row: "4" over "2".
class const _ThisWeekUsual({
  required final int thisWeek,
  required final double usual,
  final bool accent = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return SizedBox(
      width: 28.0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '$thisWeek',
            style: TextStyle(
              fontFamily: Mono.serif,
              fontSize: 18,
              height: 1.1,
              fontWeight: FontWeight.w500,
              color: accent ? scheme.primary : scheme.onSurface,
            ),
          ),
          Text(_usual(usual), style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// The week's games, to pick up to [kWeeklyGamesToReview] to review: returns the ids picked.
class const _ChooseGamesScreen(final IList<WeekGame> games, final ISet<String> picked)
    extends StatefulWidget {
  static Route<ISet<String>> buildRoute(IList<WeekGame> games, ISet<String> picked) =>
      buildScreenRoute(screen: _ChooseGamesScreen(games, picked));

  @override
  State<_ChooseGamesScreen> createState() => _ChooseGamesScreenState();
}

class _ChooseGamesScreenState() extends State<_ChooseGamesScreen> {
  late ISet<String> _chosen = widget.picked;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    // Reviewed games are shown, but last.
    final games = [
      ...widget.games.where((g) => !g.reviewed),
      ...widget.games.where((g) => g.reviewed),
    ];
    return PlatformScaffold(
      appBar: PlatformAppBar(
        borderless: true,
        title: const Text("This week's games"),
        actions: [
          TextButton(
            key: const ValueKey('choose-games-done'),
            onPressed: () => Navigator.of(context).pop(_chosen),
            child: const Text('Done'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          16.0,
          8.0,
          16.0,
          24.0,
        ).add(MediaQuery.paddingOf(context)),
        children: [
          Text(
            'Pick up to ${_numberWord(kWeeklyGamesToReview).toLowerCase()}.',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
          for (final game in games)
            MonoRow(
              key: ValueKey('pick-${game.id.value}'),
              leading: MonoCheck(
                _chosen.contains(game.id.value) ? MonoCheckState.accent : MonoCheckState.off,
              ),
              title: 'vs ${game.opponent} · ${weekGameResult(game)}',
              subtitle: [
                if (game.timeControl.isNotEmpty) game.timeControl.split(' ').first,
                DateFormat.EEEE().format(game.playedAt),
                if (game.reviewed) 'reviewed' else weekGameWhy(game),
              ].join(' · '),
              onTap: () => setState(() {
                if (_chosen.contains(game.id.value)) {
                  _chosen = _chosen.remove(game.id.value);
                } else if (_chosen.length < kWeeklyGamesToReview) {
                  _chosen = _chosen.add(game.id.value);
                }
              }),
            ),
        ],
      ),
    );
  }
}

/// The review of the week, finished: the week ahead.
class const _Done({required final WeeklyReviewData data}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final done = data.done!;
    final focus = done.focusTag != null
        ? ref.read(tagListProvider.notifier).byId(done.focusTag!)?.label ?? done.focusTag
        : null;
    final focusOption = data.focusOptions.where((o) => o.tagId == done.focusTag).firstOrNull;
    final past = ref.watch(pastReviewsProvider).value ?? const IListConst<WeeklyReviewRecord>([]);
    final inARow = weeksInARow(past);
    final plan = done.plan;
    final prefs = ref.watch(reminderPrefsProvider);
    final next = lastWeeklyReviewTime(
      prefs.weeklyDay,
      prefs.weeklyTime,
      DateTime.now(),
    ).add(const Duration(days: 7));
    final weekNumber = () {
      final readyAt = DateTime.parse(data.weekKey);
      final thursday = readyAt.add(Duration(days: DateTime.thursday - readyAt.weekday));
      return (thursday.difference(DateTime(thursday.year)).inDays ~/ 7) + 1;
    }();
    final xp = kWeeklyReviewXp + kMoveTaggedXp * done.tagged;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 10.0, 16.0, 28.0).add(MediaQuery.paddingOf(context)),
      children: [
        Text(
          'WEEK $weekNumber · DONE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4.0),
        ReviewTitle(focus == null ? 'Review done.' : 'Next week,\n$focus.'),
        StatStrip(
          valueSize: 24,
          dividers: true,
          stats: [
            (value: '+$xp', label: done.tagged > 0 ? 'XP · 50 + tags' : 'XP'),
            (value: '$inARow', label: inARow == 1 ? 'week' : 'weeks in a row'),
            (
              value: '${done.gamesReviewed}',
              label: done.gamesReviewed == 1 ? 'game reviewed' : 'games reviewed',
            ),
          ],
        ),
        const SizedBox(height: 20.0),
        const ListSectionHeader(title: Text('Your week ahead')),
        if (focus != null)
          MonoRow(
            leading: Icon(Icons.track_changes, size: 18, color: scheme.onSurface),
            title: 'Focus · $focus',
            subtitle: focusOption == null
                ? null
                : '${focusOption.thisWeek} this week · usually ${_usual(focusOption.usual)}',
          ),
        if (done.rule case final rule?)
          MonoRow(
            leading: Icon(Icons.flag_outlined, size: 18, color: scheme.onSurface),
            title: 'Rule',
            subtitle: rule,
          ),
        if (plan != null)
          MonoRow(
            key: const ValueKey('done-plan'),
            leading: Icon(Icons.fitness_center, size: 18, color: scheme.onSurface),
            title: 'Plan',
            subtitle: planSummary(plan),
          ),
        if (inARow >= 4)
          Padding(
            padding: const EdgeInsets.only(top: 14.0),
            child: Row(
              children: [
                Icon(Icons.emoji_events_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 10.0),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: 'Weekly reviewer',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: ' · $inARow reviews in a row'),
                    ],
                  ),
                  style: TextStyle(fontSize: 13, color: scheme.onSurface),
                ),
              ],
            ),
          ),
        const SizedBox(height: 24.0),
        BlockButton(
          key: const ValueKey('weekly-see-you'),
          label: 'See you ${DateFormat('EEEE d MMMM').format(next)}',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

/// The weekly review shown on Progress: this week's (ready, or done with its focus and rule), and
/// the past reviews.
class const WeeklyReviewEntry({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(weeklyReviewProvider).value;
    if (data == null) return const SizedBox.shrink();
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final current = data.done ?? data.previous;
    final focus = current?.focusTag != null
        ? tagList.byId(current!.focusTag!)?.label ?? current.focusTag
        : null;
    final past = ref.watch(pastReviewsProvider).value ?? const IListConst<WeeklyReviewRecord>([]);
    final prefs = ref.watch(reminderPrefsProvider);
    const days = [
      'Mondays',
      'Tuesdays',
      'Wednesdays',
      'Thursdays',
      'Fridays',
      'Saturdays',
      'Sundays',
    ];
    return Padding(
      padding: Styles.horizontalBodyPadding.add(const EdgeInsets.only(top: 16.0)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListSectionHeader(
            title: const Text('Weekly review'),
            trailing: Text(
              '${days[(prefs.weeklyDay - 1).clamp(0, 6)]} '
              '${prefs.weeklyTime.hour.toString().padLeft(2, '0')}:'
              '${prefs.weeklyTime.minute.toString().padLeft(2, '0')}',
            ),
          ),
          ListTile(
            key: const ValueKey('weekly-review-entry'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_month_outlined),
            title: Text(
              data.done != null ? "This week's review · done" : "This week's review · ready",
            ),
            subtitle: Text(
              [
                if (focus != null) 'Focus: $focus',
                if (current?.rule case final rule?) 'rule: $rule',
                if (focus == null && current?.rule == null) 'Your games and mistakes, step by step',
              ].join(' · '),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).pushHidingTabBar(WeeklyReviewScreen.buildRoute()),
          ),
          if (past.isNotEmpty)
            ListTile(
              key: const ValueKey('past-reviews'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: const Text('Past reviews'),
              subtitle: Text('${past.length} done · ${weeksInARow(past)}-week streak'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(PastReviewsScreen.buildRoute()),
            ),
        ],
      ),
    );
  }
}

/// The weekly reviews finished, the latest first; each opens what was chosen and done.
class const PastReviewsScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const PastReviewsScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final past = ref.watch(pastReviewsProvider);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Past reviews')),
      body: switch (past) {
        AsyncData(:final value) when value.isEmpty => const Center(
          child: Text('No weekly reviews finished yet.'),
        ),
        AsyncData(:final value) => ListView(
          children: [
            for (final record in value)
              ListTile(
                key: ValueKey('past-${record.weekKey}'),
                title: Text(_weekLabel(record.weekKey)),
                subtitle: Text(
                  [
                    if (record.focusTag case final f?) 'Focus: ${tagList.byId(f)?.label ?? f}',
                    if (record.rule case final r?) 'rule: $r',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(PastReviewScreen.buildRoute(record)),
              ),
          ],
        ),
        AsyncError() => const Center(child: Text('Could not load your reviews.')),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }
}

/// "22–28 November": the week a review of [weekKey] covered.
String _weekLabel(String weekKey) {
  final window = weekWindow(DateTime.parse(weekKey));
  final last = window.to.subtract(const Duration(days: 1));
  return '${DateFormat.MMMd().format(window.from)} – ${DateFormat.MMMd().format(last)}';
}

/// A past weekly review, read-only: the focus, rule and plan chosen, and what was done.
class const PastReviewScreen(final WeeklyReviewRecord record, {super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute(WeeklyReviewRecord record) =>
      buildScreenRoute(screen: PastReviewScreen(record));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final focus = record.focusTag == null
        ? null
        : tagList.byId(record.focusTag!)?.label ?? record.focusTag;
    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text(_weekLabel(record.weekKey))),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          StatStrip(
            valueSize: 24,
            dividers: true,
            stats: [
              (value: '${record.gamesReviewed}', label: 'games reviewed'),
              (value: '${record.cardsRight} / ${record.cardsDone}', label: 'positions solved'),
              (value: '${record.tagged}', label: 'moves tagged'),
            ],
          ),
          const SizedBox(height: 20.0),
          const ListSectionHeader(title: Text('Chosen for the week after')),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Focus'),
            subtitle: Text(focus ?? 'None'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Rule'),
            subtitle: Text(record.rule ?? 'None'),
          ),
          if (record.plan case final plan?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Plan'),
              subtitle: Text(planSummary(plan)),
            ),
          if (record.ruleKept case final kept?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text("The week before's rule"),
              subtitle: Text('Kept: ${kept.label}'),
            ),
          const SizedBox(height: 8.0),
          Text(
            'Done ${DateFormat.yMMMd().format(record.doneAt)}',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

/// The weekly review ready, on Home: until it's done or dismissed.
class const WeeklyReviewNotice({super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<WeeklyReviewNotice> createState() => _WeeklyReviewNoticeState();
}

class _WeeklyReviewNoticeState() extends ConsumerState<WeeklyReviewNotice> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(reminderPrefsProvider);
    final data = ref.watch(weeklyReviewProvider).value;
    if (!prefs.weeklyReview ||
        _dismissed ||
        data == null ||
        data.done != null ||
        isWeeklyReviewNoticeDismissed(data.weekKey)) {
      return const SizedBox.shrink();
    }
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 0.0),
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: scheme.primary, width: 2)),
        ),
        padding: const EdgeInsets.only(left: 12.0),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Your weekly review is ready',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${data.games.length} games · ${data.cardIds.length} positions to redo',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pushHidingTabBar(WeeklyReviewScreen.buildRoute()),
              child: const Text('Start'),
            ),
            IconButton(
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                dismissWeeklyReviewNotice(data.weekKey);
                setState(() => _dismissed = true);
              },
            ),
          ],
        ),
      ),
    );
  }
}
