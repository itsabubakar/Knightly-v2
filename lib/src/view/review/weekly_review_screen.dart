import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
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
import 'package:lichess_mobile/src/view/review/to_tag_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The steps of the weekly review; the last three are the parts of step 6, Next week.
enum _Step(final int number, final String name, final String title) {
  week(1, 'Look back', 'Your week.'),
  games(2, 'Review games', 'Your games.'),
  tag(3, 'Tag the rest', 'Tag the rest.'),
  redo(4, 'Redo', 'Redo your mistakes.'),
  patterns(5, 'What came back', 'What came back.'),
  focus(6, 'Next week · 1 of 3', 'One focus.'),
  rule(6, 'Next week · 2 of 3', 'One rule.'),
  plan(6, 'Next week · 3 of 3', 'The plan.'),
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

  /// The positions redone, and those right the first time (after a session).
  ({int done, int right})? _redo;
  Map<String, ({bool right})> _redoResults = const {};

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

  /// The steps with something in them: Tag the rest and Redo are left out when empty.
  List<_Step> _steps(WeeklyReviewData data) => [
    for (final step in _Step.values)
      if (switch (step) {
        _Step.tag => data.toTag > 0,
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
            cardsDone: _redo?.done ?? 0,
            cardsRight: _redo?.right ?? 0,
            tagged: [
              ...data.focusOptions,
              ...data.goodOptions,
            ].fold(0, (sum, option) => sum + option.thisWeek),
          ),
        );
    if (mounted) setState(() => _finishing = false);
  }

  Future<void> _redoSession(WeeklyReviewData data) async {
    final actions = ref.read(weeklyReviewActionsProvider);
    final before = await actions.cardStates(data.cardIds);
    if (!mounted) return;
    await Navigator.of(context)
        .push(TrainingSessionScreen.buildRoute(title: 'This week', cardIds: data.cardIds));
    final after = await actions.cardStates(data.cardIds);
    final results = <String, ({bool right})>{};
    for (final MapEntry(key: id, value: now) in after.entries) {
      final was = before[id];
      if (was == null) continue;
      if (now.lapses > was.lapses) {
        results[id] = (right: false);
      } else if (now.reps > was.reps) {
        results[id] = (right: true);
      }
    }
    if (!mounted) return;
    setState(() {
      _redoResults = results;
      _redo = (done: results.length, right: results.values.where((r) => r.right).length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(weeklyReviewProvider);
    final steps = switch (data) {
      AsyncData(value: final value?) => _steps(value),
      _ => _Step.values.toList(),
    };
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(
          data.value?.done != null
              ? 'Weekly review'
              : '${_step.number} of ${steps.map((s) => s.number).toSet().length} · ${_step.name}',
        ),
      ),
      body: switch (data) {
        AsyncData(value: final value?) when value.done != null => _Done(data: value),
        AsyncData(value: final value?) => _body(context, value, steps),
        AsyncData() => const Center(child: Text('Sign in for your weekly review.')),
        AsyncError() => const Center(child: Text('Could not load your week.')),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }

  Widget _body(BuildContext context, WeeklyReviewData data, List<_Step> steps) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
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
    String usual(double value) => value.toStringAsFixed(value % 1 == 0 ? 0 : 1);
    final index = steps.indexOf(_step).clamp(0, steps.length - 1);
    final picked = _picked(data);

    final content = switch (_step) {
      _Step.week => [
        _Numbers([
          ('${data.games.length}', 'games'),
          (
            '${data.games.where((g) => g.result == GameResult.win).length}–'
                '${data.games.where((g) => g.result == GameResult.draw).length}–'
                '${data.games.where((g) => g.result == GameResult.loss).length}',
            'won · drawn · lost',
          ),
          ('${data.activeDays}', 'days played'),
        ]),
        if (data.previous?.focusTag case final focus?) ...[
          const SizedBox(height: 24.0),
          ListSectionHeader(title: const Text("Last week's focus"), trailing: Text(label(focus))),
          Row(
            children: [
              Text(
                '${data.focusCounts?.thisWeek ?? 0}',
                key: const ValueKey('focus-this-week'),
                style: TextStyle(fontFamily: Mono.serif, fontSize: 54, color: scheme.primary),
              ),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text(
                  [
                    '${data.focusCounts?.thisWeek == 1 ? 'time' : 'times'} this week',
                    if (data.focusUsual case final u?) 'usually ${usual(u)}',
                  ].join('\n'),
                  style: muted,
                ),
              ),
            ],
          ),
          if (data.focusSeries.length > 1)
            SizedBox(
              height: 36.0,
              child: Sparkline(values: data.focusSeries, color: scheme.primary),
            ),
          if (data.focusCase case final c?)
            ListTile(
              key: const ValueKey('focus-case'),
              contentPadding: EdgeInsets.zero,
              title: const Text('The latest this week'),
              subtitle: Text(
                'vs ${c.opponent} · ${DateFormat.EEEE().format(c.playedAt)} · '
                'move ${(c.ply + 1) ~/ 2} · ${c.san}',
              ),
              trailing: const Icon(Icons.chevron_right),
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
          const SizedBox(height: 16.0),
          const ListSectionHeader(title: Text('Your plan'), trailing: Text('tracked by Knightly')),
          if (progress.redoPlanned > 0)
            _PlanRow(
              done: progress.redoDone >= progress.redoPlanned,
              title: 'Redo sessions',
              detail: '${progress.redoDone} of ${progress.redoPlanned} days',
            ),
          if (progress.puzzleTarget case final target?)
            _PlanRow(
              done: progress.puzzles >= target,
              title: 'Puzzles',
              detail: '${progress.puzzles} of $target solved',
            ),
        ],
        if (data.rule case final rule?) ...[
          const SizedBox(height: 16.0),
          ListSectionHeader(title: const Text('Your rule'), trailing: Text(rule)),
          Text('Did you follow it?', style: muted),
          const SizedBox(height: 10.0),
          Wrap(
            spacing: 8.0,
            children: [
              for (final kept in RuleKept.values)
                ChoiceChip(
                  key: ValueKey('rule-kept-${kept.name}'),
                  label: Text(kept.label),
                  selected: _ruleKept == kept,
                  onSelected: (_) => setState(() => _ruleKept = kept),
                ),
            ],
          ),
        ],
        if (data.previous == null) ...[
          const SizedBox(height: 16.0),
          Text(
            'Each week: look at the games that need it, tag what the analysis flagged, redo your '
            'mistakes, see what came back, then choose one thing to work on next week, with a rule '
            'and a plan.',
            style: muted,
          ),
        ],
      ],
      _Step.games => [
        Text(
          'Go through each to the end and tag what matters. Losses with flagged moves first, then '
          'the games you won or drew with flagged moves: a lucky win teaches as much as a loss.',
          style: muted,
        ),
        const SizedBox(height: 8.0),
        if (picked.isEmpty)
          const Text('No games this week.')
        else
          for (final game in picked)
            ListTile(
              key: ValueKey('week-game-${game.id.value}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                game.reviewed ? Icons.check_circle : Icons.circle_outlined,
                color: game.reviewed ? scheme.primary : null,
              ),
              title: Text('vs ${game.opponent}'),
              subtitle: Text(game.reviewed ? 'Reviewed' : weekGameReason(game)),
              trailing: game.reviewed
                  ? null
                  : Text(
                      'Review',
                      style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
                    ),
              onTap: () async {
                await Navigator.of(context).pushHidingTabBar(
                  AnalysisScreen.buildRoute(
                    AnalysisOptions.archivedGame(orientation: game.side, gameId: game.id),
                  ),
                );
                ref.invalidate(weeklyReviewProvider);
              },
            ),
        if (data.games.length > picked.length || _picks != null)
          ListTile(
            key: const ValueKey('choose-games'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Choose other games'),
            subtitle: Text('All ${data.games.length} from this week'),
            onTap: () => _chooseGames(data, picked),
          ),
      ],
      _Step.tag => [
        Text(
          "The analysis flagged ${data.toTag} ${data.toTag == 1 ? 'move' : 'moves'} you haven't "
          'tagged. One at a time: what went wrong? The best move stays hidden, since these '
          'positions come back in the next step.',
          style: muted,
        ),
        const SizedBox(height: 16.0),
        FilledButton(
          key: const ValueKey('tag-the-rest'),
          onPressed: () async {
            await Navigator.of(context).push(
              ToTagScreen.buildRoute(gameIds: {for (final g in data.games) g.id.value}.toISet()),
            );
            ref.invalidate(weeklyReviewProvider);
          },
          child: Text('Tag ${data.toTag} ${data.toTag == 1 ? 'move' : 'moves'}'),
        ),
      ],
      _Step.redo => [
        Text(
          "The week's mistakes as positions to solve. Your note on a move shows once you've "
          'answered.',
          style: muted,
        ),
        const SizedBox(height: 16.0),
        if (_redo case (:final done, :final right)) ...[
          Text(
            '$right of $done solved.',
            key: const ValueKey('redo-result'),
            style: TextStyle(fontFamily: Mono.serif, fontSize: 24, color: scheme.onSurface),
          ),
          if (done > right)
            Text('The ones you missed come back in Training tomorrow.', style: muted),
          ..._redoByTag(label),
          const SizedBox(height: 12.0),
        ],
        FilledButton.icon(
          key: const ValueKey('redo-week-mistakes'),
          icon: const Icon(Icons.play_arrow),
          label: Text(
            '${_redo == null ? 'Redo' : 'Again'} ${data.cardIds.length} '
            '${data.cardIds.length == 1 ? 'position' : 'positions'}',
          ),
          onPressed: () => _redoSession(data),
        ),
      ],
      _Step.patterns => [
        Text('Your tags this week, against your usual week.', style: muted),
        const SizedBox(height: 12.0),
        const ListSectionHeader(title: Text('Mistakes'), trailing: Text('this week · usual')),
        if (data.focusOptions.where((o) => o.thisWeek > 0).isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: Text('No mistakes tagged this week.', style: muted),
          ),
        for (final option in data.focusOptions.where((o) => o.thisWeek > 0))
          _PatternRow(
            option: option,
            label: label(option.tagId),
            isFocus: option.tagId == data.previous?.focusTag,
            onTap: () =>
                Navigator.of(context)
                    .push(PatternScreen.buildRoute(option.tagId, range: data.window)),
          ),
        if (data.goodOptions.any((o) => o.thisWeek > 0)) ...[
          const SizedBox(height: 12.0),
          const ListSectionHeader(title: Text('Going well')),
          for (final option in data.goodOptions.where((o) => o.thisWeek > 0))
            _PatternRow(
              option: option,
              label: label(option.tagId),
              isFocus: false,
              onTap: () =>
                  Navigator.of(context)
                      .push(PatternScreen.buildRoute(option.tagId, range: data.window)),
            ),
        ],
      ],
      _Step.focus => [
        Text(
          'What do you want to see less of next week? You choose: the evidence is in the step '
          'before.',
          style: muted,
        ),
        if (data.focusOptions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Text(
              'No mistakes tagged lately: tag a few moves first, then choose.',
              style: muted,
            ),
          ),
        RadioGroup<String>(
          groupValue: _focus,
          onChanged: (value) => setState(() => _focus = value),
          child: Column(
            children: [
              for (final option in data.focusOptions)
                RadioListTile<String>(
                  key: ValueKey('focus-${option.tagId}'),
                  contentPadding: EdgeInsets.zero,
                  value: option.tagId,
                  title: Text(label(option.tagId)),
                  subtitle: Text(
                    [
                      if (option.tagId == data.previous?.focusTag) 'Keep it',
                      '${option.thisWeek} · usually ${usual(option.usual)}',
                      if (option.phase case final phase?) 'mostly ${phase.label.toLowerCase()}',
                    ].join(' · '),
                  ),
                ),
            ],
          ),
        ),
      ],
      _Step.rule => [
        Text('A short habit, shown when a game starts. Asked about next Saturday.', style: muted),
        RadioGroup<String>(
          groupValue: _writing ? '\u0000own' : _rule,
          onChanged: (value) => setState(() {
            _writing = value == '\u0000own';
            if (!_writing) _rule = value;
          }),
          child: Column(
            children: [
              if (kRuleSuggestions[_focus] case final suggestion? when suggestion != data.rule)
                RadioListTile<String>(
                  key: const ValueKey('suggested-rule'),
                  contentPadding: EdgeInsets.zero,
                  value: suggestion,
                  title: Text(suggestion),
                  subtitle: Text('A common habit for ${label(_focus!)}'),
                ),
              if (data.rule case final rule?)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: rule,
                  title: Text(rule),
                  subtitle: Text(
                    _ruleKept == null
                        ? "Last week's"
                        : "Last week's · you said ${_ruleKept!.label}",
                  ),
                ),
              const RadioListTile<String>(
                key: ValueKey('write-rule'),
                contentPadding: EdgeInsets.zero,
                value: '\u0000own',
                title: Text('Write a rule'),
              ),
            ],
          ),
        ),
        if (_writing)
          TextField(
            key: const ValueKey('own-rule'),
            controller: _ownRule,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'e.g. Check every capture',
            ),
          ),
      ],
      _Step.plan => [
        Text(
          _focus == null
              ? 'Practice for the week. Knightly tracks it; next Saturday shows how it went.'
              : 'Practice for ${label(_focus!)}. Knightly tracks it; next Saturday shows how it '
                    'went.',
          style: muted,
        ),
        const SizedBox(height: 8.0),
        SwitchListTile.adaptive(
          key: const ValueKey('plan-puzzles'),
          contentPadding: EdgeInsets.zero,
          title: Text(switch (kTagPuzzleThemes[_focus]) {
            final themes? when themes.isNotEmpty =>
              'Puzzles: ${themes.map((t) => t.l10n(context.l10n).name).join(', ')}',
            _ => 'Puzzles',
          }),
          subtitle: const Text('Shown in Today'),
          value: _puzzlesPerDay != null,
          onChanged: (on) => setState(() => _puzzlesPerDay = on ? 10 : null),
        ),
        if (_puzzlesPerDay != null)
          Wrap(
            spacing: 8.0,
            children: [
              for (final n in kPlanPuzzleChoices)
                ChoiceChip(
                  label: Text('$n a day'),
                  selected: _puzzlesPerDay == n,
                  onSelected: (_) => setState(() => _puzzlesPerDay = n),
                ),
            ],
          ),
        SwitchListTile.adaptive(
          key: const ValueKey('plan-redo'),
          contentPadding: EdgeInsets.zero,
          title: Text(
            _focus == null ? 'Redo your positions' : 'Redo your ${label(_focus!)} positions',
          ),
          subtitle: const Text('On the days you pick, in Today'),
          value: _redoDays.isNotEmpty,
          onChanged: (on) =>
              setState(() => _redoDays = on ? kDefaultWeeklyPlan.redoDays : const ISetConst({})),
        ),
        if (_redoDays.isNotEmpty)
          Wrap(
            spacing: 6.0,
            children: [
              for (var day = 1; day <= 7; day++)
                FilterChip(
                  key: ValueKey('redo-day-$day'),
                  label: Text(kWeekdayInitials[day - 1]),
                  showCheckmark: false,
                  selected: _redoDays.contains(day),
                  onSelected: (on) =>
                      setState(() => _redoDays = on ? _redoDays.add(day) : _redoDays.remove(day)),
                ),
            ],
          ),
        SwitchListTile.adaptive(
          key: const ValueKey('plan-check-in'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Midweek check-in'),
          subtitle: const Text('Wednesday evening: your focus so far'),
          value: _checkIn,
          onChanged: (on) => setState(() => _checkIn = on),
        ),
        SwitchListTile.adaptive(
          key: const ValueKey('plan-rule-at-start'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Show the rule when a game starts'),
          value: _ruleAtStart,
          onChanged: (on) => setState(() => _ruleAtStart = on),
        ),
      ],
    };

    final last = index == steps.length - 1;
    return Column(
      children: [
        LinearProgressIndicator(
          value: _step.number / 6,
          minHeight: 3.0,
          color: scheme.primary,
          backgroundColor: scheme.outlineVariant,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 24.0),
            children: [
              Text(
                _step.title,
                style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
              ),
              const SizedBox(height: 8.0),
              ...content,
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 12.0),
            child: Row(
              children: [
                if (index > 0)
                  TextButton(
                    onPressed: () => setState(() => _step = steps[index - 1]),
                    child: const Text('Back'),
                  ),
                const Spacer(),
                if (!last)
                  FilledButton(
                    key: const ValueKey('weekly-next'),
                    onPressed: () => setState(() => _step = steps[index + 1]),
                    child: Text('Next: ${steps[index + 1].name.split(' · ').first.toLowerCase()}'),
                  )
                else
                  FilledButton(
                    key: const ValueKey('weekly-finish'),
                    onPressed: _finishing ? null : () => _finish(data),
                    child: const Text('Finish review · +$kWeeklyReviewXp XP'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The positions redone, by the tag of their move: "Missed tactic · 2 of 2".
  List<Widget> _redoByTag(String Function(String id) label) {
    final games = ref.watch(reviewedGamesProvider).value ?? const IListConst<ReviewedGame>([]);
    final tagOf = <String, String>{
      for (final g in games)
        for (final tag in g.tags) '${g.info.gameId.value}:${tag.ply}': tag.tagId,
    };
    final byTag = <String, ({int done, int right})>{};
    for (final MapEntry(key: id, value: result) in _redoResults.entries) {
      final parts = id.split(':');
      final ply = parts.length == 3 ? int.tryParse(parts[2]) : null;
      final tag = ply == null ? null : tagOf['${parts[1]}:${ply + 1}'];
      final key = tag ?? '';
      final was = byTag[key] ?? (done: 0, right: 0);
      byTag[key] = (done: was.done + 1, right: was.right + (result.right ? 1 : 0));
    }
    return [
      for (final MapEntry(key: tag, value: count) in byTag.entries)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tag.isEmpty ? 'Not tagged' : label(tag)),
          trailing: Text('${count.right} of ${count.done}'),
        ),
    ];
  }

  Future<void> _chooseGames(WeeklyReviewData data, List<WeekGame> picked) async {
    final chosen = {for (final g in picked) g.id.value};
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                title: const Text("This week's games", style: Styles.sectionTitle),
                subtitle: const Text('Pick up to three'),
                trailing: TextButton(
                  onPressed: () => Navigator.of(context).pop(chosen),
                  child: const Text('Done'),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final game in data.games)
                      CheckboxListTile.adaptive(
                        key: ValueKey('pick-${game.id.value}'),
                        value: chosen.contains(game.id.value),
                        title: Text('vs ${game.opponent}'),
                        subtitle: Text(game.reviewed ? 'Reviewed' : weekGameReason(game)),
                        onChanged: (on) => setSheetState(() {
                          if (on == true && chosen.length < kWeeklyGamesToReview) {
                            chosen.add(game.id.value);
                          } else if (on == false) {
                            chosen.remove(game.id.value);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (result != null && mounted) setState(() => _picks = result.toISet());
  }
}

/// A row of numbers with their labels.
class const _Numbers(final List<(String, String)> numbers) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12.0),
      child: Row(
        children: [
          for (final (value, label) in numbers)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(fontFamily: Mono.serif, fontSize: 28, color: scheme.onSurface),
                  ),
                  Text(label, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A part of last week's plan, ticked when done.
class const _PlanRow({
  required final bool done,
  required final String title,
  required final String detail,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        done ? Icons.check_circle : Icons.circle_outlined,
        color: done ? scheme.primary : null,
      ),
      title: Text(title),
      subtitle: Text(detail),
    );
  }
}

/// A tag of the week: this week's moves against the usual, with the phase most were in.
class const _PatternRow({
  required final FocusOption option,
  required final String label,
  required final bool isFocus,
  required final VoidCallback onTap,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final usual = option.usual.toStringAsFixed(option.usual % 1 == 0 ? 0 : 1);
    return ListTile(
      key: ValueKey('week-pattern-${option.tagId}'),
      contentPadding: EdgeInsets.zero,
      title: Text(isFocus ? '$label · your focus' : label),
      subtitle: Text(
        [
          'usually $usual',
          if (option.phase case final phase?) 'mostly ${phase.label.toLowerCase()}',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${option.thisWeek}',
            style: TextStyle(
              fontFamily: Mono.serif,
              fontSize: 20,
              color: isFocus ? scheme.primary : scheme.onSurface,
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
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
    final past = ref.watch(pastReviewsProvider).value ?? const IListConst<WeeklyReviewRecord>([]);
    final inARow = weeksInARow(past);
    final plan = done.plan;
    final prefs = ref.watch(reminderPrefsProvider);
    final next = lastWeeklyReviewTime(
      prefs.weeklyDay,
      prefs.weeklyTime,
      DateTime.now(),
    ).add(const Duration(days: 7));
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Text(
          focus == null ? 'Review done.' : 'Next week,\n$focus.',
          style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
        ),
        const SizedBox(height: 12.0),
        _Numbers([
          ('+$kWeeklyReviewXp', 'XP'),
          ('$inARow', inARow == 1 ? 'week' : 'weeks in a row'),
          ('${done.gamesReviewed}', done.gamesReviewed == 1 ? 'game reviewed' : 'games reviewed'),
        ]),
        const SizedBox(height: 20.0),
        const ListSectionHeader(title: Text('Your week ahead')),
        if (focus != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.track_changes),
            title: const Text('Focus'),
            subtitle: Text(focus),
          ),
        if (done.rule case final rule?)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Rule'),
            subtitle: Text(rule),
          ),
        if (plan != null)
          ListTile(
            key: const ValueKey('done-plan'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.fitness_center),
            title: const Text('Plan'),
            subtitle: Text(planSummary(plan)),
          ),
        const SizedBox(height: 16.0),
        Text(
          'See you ${DateFormat.EEEE().format(next)} ${DateFormat.MMMd().format(next)}.',
          style: TextStyle(color: scheme.onSurfaceVariant),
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
            onTap: () => Navigator.of(context).push(WeeklyReviewScreen.buildRoute()),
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
          _Numbers([
            ('${record.gamesReviewed}', 'games reviewed'),
            ('${record.cardsRight} / ${record.cardsDone}', 'positions solved'),
            ('${record.tagged}', 'moves tagged'),
          ]),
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
              onPressed: () => Navigator.of(context).push(WeeklyReviewScreen.buildRoute()),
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
