import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/to_tag_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The steps of the weekly review.
enum _Step(final String title) {
  week('Your week.'),
  games('Games to review.'),
  mistakes('Redo your mistakes.'),
  next('Next week.'),
}

/// The weekly review: the week's games and mistakes in four short steps, then a focus and a rule
/// for the next week, chosen by the user.
class const WeeklyReviewScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const WeeklyReviewScreen());

  @override
  ConsumerState<WeeklyReviewScreen> createState() => _WeeklyReviewScreenState();
}

class _WeeklyReviewScreenState() extends ConsumerState<WeeklyReviewScreen> {
  _Step _step = _Step.week;
  RuleKept? _ruleKept;
  String? _focus;
  bool _focusSet = false;

  /// The rule chosen: one of the options, or [_ownRule] when null and [_writing].
  String? _rule;
  bool _ruleSet = false;
  bool _writing = false;
  final _ownRule = TextEditingController();
  bool _finishing = false;

  @override
  void dispose() {
    _ownRule.dispose();
    super.dispose();
  }

  Future<void> _finish(WeeklyReviewData data) async {
    setState(() => _finishing = true);
    await ref
        .read(weeklyReviewActionsProvider)
        .finish(
          weekKey: data.weekKey,
          focusTag: _focus,
          rule: _writing ? _ownRule.text : _rule,
          ruleKept: _ruleKept,
        );
    if (mounted) setState(() => _finishing = false);
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(weeklyReviewProvider);
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(data.value?.done != null ? 'Weekly review' : 'Step ${_step.index + 1} of 4'),
      ),
      body: switch (data) {
        AsyncData(value: final value?) when value.done != null => _Done(data: value),
        AsyncData(value: final value?) => _body(context, value),
        AsyncData() => const Center(child: Text('Sign in for your weekly review.')),
        AsyncError() => const Center(child: Text('Could not load your week.')),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }

  Widget _body(BuildContext context, WeeklyReviewData data) {
    final scheme = ColorScheme.of(context);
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
    final range =
        '${DateFormat.MMMd().format(data.window.from)} – '
        '${DateFormat.MMMd().format(data.window.to.subtract(const Duration(days: 1)))}';

    final content = switch (_step) {
      _Step.week => [
        Text(
          'Weekly review · $range',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
        ),
        _Numbers([
          ('${data.games.length}', 'games'),
          (
            '${data.games.where((g) => g.result == GameResult.win).length}–'
                '${data.games.where((g) => g.result == GameResult.draw).length}–'
                '${data.games.where((g) => g.result == GameResult.loss).length}',
            'won · drawn · lost',
          ),
        ]),
        const SizedBox(height: 8.0),
        _Numbers([
          ('${data.toReview.where((g) => !g.reviewed).length}', 'games to review'),
          ('${data.cardIds.length}', 'positions to redo'),
          ('${data.toTag}', 'moves to tag'),
        ]),
        const SizedBox(height: 24.0),
        if (data.previous?.focusTag case final focus?) ...[
          const Text("Last week's focus", style: Styles.sectionTitle),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label(focus), style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              '${data.focusCounts?.thisWeek ?? 0} this week · '
              '${data.focusCounts?.weekBefore ?? 0} the week before',
            ),
          ),
        ],
        if (data.rule case final rule?) ...[
          const SizedBox(height: 8.0),
          Text('Your rule · $rule', style: Styles.sectionTitle),
          const SizedBox(height: 4.0),
          Text('Did you follow it this week?', style: TextStyle(color: scheme.onSurfaceVariant)),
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
        if (data.previous == null)
          Text(
            'Each week: look at the games that need it, redo your mistakes, and choose one thing to '
            'work on next week, with a rule to keep.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
      ],
      _Step.games => [
        Text(
          'The ones that need it most: losses first, then the most flagged mistakes.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8.0),
        if (data.toReview.isEmpty)
          const Text('No games this week.')
        else
          for (final game in data.toReview)
            ListTile(
              key: ValueKey('week-game-${game.id.value}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                game.reviewed ? Icons.check_circle : Icons.radio_button_unchecked,
                color: game.reviewed ? scheme.primary : null,
              ),
              title: Text(
                [
                  'vs ${game.opponent}',
                  switch (game.result) {
                    GameResult.win => 'Won',
                    GameResult.loss => 'Lost',
                    GameResult.draw => 'Drawn',
                    null => null,
                  },
                ].nonNulls.join(' · '),
              ),
              subtitle: Text(
                game.reviewed
                    ? 'Reviewed'
                    : game.flagged == 0
                    ? 'Not looked at yet'
                    : '${game.flagged} ${game.flagged == 1 ? 'move' : 'moves'} flagged',
              ),
              trailing: game.reviewed ? null : const Text('Review'),
              onTap: () async {
                await Navigator.of(context).pushHidingTabBar(
                  AnalysisScreen.buildRoute(
                    AnalysisOptions.archivedGame(orientation: game.side, gameId: game.id),
                  ),
                );
                ref.invalidate(weeklyReviewProvider);
              },
            ),
        const SizedBox(height: 8.0),
        Text(
          'Each opens on the analysis board with the best move arrow locked until the end. Tag the '
          'moves that matter, judge the game and note the lesson.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
        ),
        if (data.toTag > 0) ...[
          const SizedBox(height: 12.0),
          OutlinedButton(
            onPressed: () async {
              await Navigator.of(context).push(ToTagScreen.buildRoute());
              ref.invalidate(weeklyReviewProvider);
            },
            child: Text('${data.toTag} ${data.toTag == 1 ? 'move' : 'moves'} to tag'),
          ),
        ],
      ],
      _Step.mistakes => [
        Text(
          data.cardIds.isEmpty
              ? "No mistakes found in this week's games yet: the analysis looks through your "
                    'rapid and slower games in the background.'
              : "The week's mistakes as positions to solve. Your note on a move shows once you've "
                    'answered.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        if (data.cardIds.isNotEmpty) ...[
          const SizedBox(height: 16.0),
          FilledButton.icon(
            key: const ValueKey('redo-week-mistakes'),
            icon: const Icon(Icons.play_arrow),
            label: Text(
              'Redo ${data.cardIds.length} '
              '${data.cardIds.length == 1 ? 'position' : 'positions'}',
            ),
            onPressed: () => Navigator.of(context)
                .push(TrainingSessionScreen.buildRoute(title: 'This week', cardIds: data.cardIds)),
          ),
        ],
      ],
      _Step.next => [
        Text(
          "Pick one thing to work on. The numbers are this week's, against the 4 weeks before.",
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12.0),
        const Text('Your focus', style: Styles.sectionTitle),
        if (data.focusOptions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Text(
              'No mistakes tagged lately: tag a few moves first, then choose.',
              style: TextStyle(color: scheme.onSurfaceVariant),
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
                      '${option.thisWeek} · usually ${option.usual.toStringAsFixed(option.usual % 1 == 0 ? 0 : 1)}',
                      if (option.phase case final phase?) 'mostly ${phase.label.toLowerCase()}',
                    ].join(' · '),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16.0),
        const Text('Your rule', style: Styles.sectionTitle),
        RadioGroup<String>(
          groupValue: _writing ? '\u0000own' : _rule,
          onChanged: (value) => setState(() {
            _writing = value == '\u0000own';
            if (!_writing) _rule = value;
          }),
          child: Column(
            children: [
              for (final rule in {?data.rule, ...data.lessons})
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: rule,
                  title: Text(rule),
                  subtitle: Text(rule == data.rule ? 'Kept from last week' : 'From your lessons'),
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
    };

    return Column(
      children: [
        LinearProgressIndicator(
          value: (_step.index + 1) / _Step.values.length,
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
                if (_step != _Step.week)
                  TextButton(
                    onPressed: () => setState(() => _step = _Step.values[_step.index - 1]),
                    child: const Text('Back'),
                  ),
                const Spacer(),
                if (_step != _Step.next)
                  FilledButton(
                    key: const ValueKey('weekly-next'),
                    onPressed: () => setState(() => _step = _Step.values[_step.index + 1]),
                    child: Text(
                      'Next: ${_Step.values[_step.index + 1].title.replaceAll('.', '').toLowerCase()}',
                    ),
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
                  Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  Text(label, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The review of the week, finished: what was chosen.
class const _Done({required final WeeklyReviewData data}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final done = data.done!;
    final focus = done.focusTag != null
        ? ref.read(tagListProvider.notifier).byId(done.focusTag!)?.label ?? done.focusTag
        : null;
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Text(
          'Review done.',
          style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
        ),
        const SizedBox(height: 8.0),
        Text(
          '+$kWeeklyReviewXp XP. See you next week.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20.0),
        if (focus != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Your focus'),
            subtitle: Text(focus),
          ),
        if (done.rule case final rule?)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Your rule'),
            subtitle: Text(rule),
          ),
      ],
    );
  }
}

/// The weekly review on Progress: ready, or done with its focus and rule.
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
    return ListTile(
      key: const ValueKey('weekly-review-entry'),
      leading: const Icon(Icons.event_repeat),
      title: Text(data.done != null ? "This week's review · done" : "This week's review · ready"),
      subtitle: Text(
        [
          if (focus != null) 'Focus: $focus',
          if (current?.rule case final rule?) 'rule: $rule',
          if (focus == null && current?.rule == null) 'Your games and mistakes, in four steps',
        ].join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(WeeklyReviewScreen.buildRoute()),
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
