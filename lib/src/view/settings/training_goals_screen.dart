import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_segmented_control.dart';
import 'package:material_ui/material_ui.dart';

/// The intensity segments: the presets, and Custom when the goals match none.
enum _Intensity(final String label) {
  light('Light'),
  regular('Regular'),
  serious('Serious'),
  custom('Custom');

  DailyGoalsPreset? get preset => switch (this) {
    light => DailyGoalsPreset.light,
    regular => DailyGoalsPreset.regular,
    serious => DailyGoalsPreset.serious,
    custom => null,
  };
}

/// A short summary of [goals], e.g. "Regular · 4 tasks · streak: 1 task a day".
String dailyGoalsSummary(DailyGoals goals) {
  final intensity = switch (goals.preset) {
    DailyGoalsPreset.light => 'Light',
    DailyGoalsPreset.regular => 'Regular',
    DailyGoalsPreset.serious => 'Serious',
    null => 'Custom',
  };
  final tasks = goals.tasksOn.length;
  final streak = goals.tasksForStreak == tasks && tasks > 1
      ? 'all tasks'
      : goals.tasksForStreak == 1
      ? '1 task a day'
      : '${goals.tasksForStreak} tasks a day';
  return '$intensity · $tasks ${tasks == 1 ? 'task' : 'tasks'} · streak: $streak';
}

/// Opens the daily goals sheet: the one editor of the goals (from Today's training, the streak on
/// Progress and Settings).
Future<void> showDailyGoalsSheet(BuildContext context) => showAdaptiveBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useRootNavigator: true,
  // Light: Home stays in view, and shows the change once the sheet closes.
  barrierColor: Colors.black.withValues(alpha: 0.18),
  builder: (_) => const DailyGoalsSheet(),
);

/// The daily goals in a sheet: the editor under "Daily goals" and Done.
class const DailyGoalsSheet({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 0.0, 8.0, 0.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Daily goals',
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 22,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
            const Flexible(child: SingleChildScrollView(child: DailyGoalsEditor())),
          ],
        ),
      ),
    );
  }
}

/// What Today's training asks for each day, and what keeps the streak (Settings → Daily
/// training): the same editor as the goals sheet.
class const TrainingGoalsScreen({super.key}) extends StatelessWidget {
  static Route<dynamic> buildRoute() {
    return buildScreenRoute(screen: const TrainingGoalsScreen());
  }

  @override
  Widget build(BuildContext context) {
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Daily training')),
      body: ListView(children: const [DailyGoalsEditor()]),
    );
  }
}

/// The daily goals: the intensity, each task with its target, and the streak rule. Each change
/// applies at once (and marks the goals as chosen).
class const DailyGoalsEditor({super.key}) extends ConsumerWidget {
  /// Saves a change, then counts the streak again with the new goals.
  Future<void> _change(WidgetRef ref, Future<void> Function(DailyGoalsPreferences) change) async {
    await change(ref.read(dailyGoalsProvider.notifier));
    await ref.read(dailyGoalsChosenProvider.notifier).markChosen();
    await ref.read(progressionProvider.notifier).recalculate();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(dailyGoalsProvider);
    final today = ref.watch(dailyTrainingProvider).value;
    final doneToday = today?.where((task) => task.isDone).length;
    final tasksOn = goals.tasksOn.length;
    final preset = goals.preset;
    final intensity = _Intensity.values.firstWhere((i) => i.preset == preset);
    final streakTasks = goals.tasksForStreak;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListSection(
          header: const Text('Intensity'),
          children: [
            Padding(
              padding: Styles.horizontalBodyPadding.add(const EdgeInsets.symmetric(vertical: 12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PlatformSegmentedControl<_Intensity>(
                    segments: [
                      for (final i in _Intensity.values)
                        if (i != _Intensity.custom || preset == null) (i, i.label),
                    ],
                    selected: intensity,
                    showSelectedIcon: false,
                    expandedInsets: EdgeInsets.zero,
                    onChanged: (i) {
                      final preset = i.preset;
                      if (preset != null) _change(ref, (n) => n.setPreset(preset));
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    switch (preset) {
                      DailyGoalsPreset.light =>
                        'Puzzle of the day, 1 game and 10 minutes of study.',
                      DailyGoalsPreset.regular =>
                        'Puzzle of the day, 1 game, 1 review and 20 minutes of study.',
                      DailyGoalsPreset.serious =>
                        'Puzzle of the day, 3 games, 2 reviews and 45 minutes of study.',
                      null => 'Your own targets. Tap a preset to start over from it.',
                    },
                    style: TextTheme.of(context).bodySmall
                        ?.copyWith(color: ColorScheme.of(context).onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
        ListSection(
          header: const Text('Tasks'),
          headerTrailing: Text('$tasksOn of ${DailyTask.values.length} on'),
          children: [
            for (final task in DailyTask.values)
              _TaskTile(
                key: ValueKey('goal-${task.name}'),
                task: task,
                goals: goals,
                onToggle: () => _change(ref, (n) => n.toggleTask(task)),
                onTarget: (target) => _change(ref, (n) => n.setTarget(task, target)),
              ),
          ],
        ),
        ListSection(
          header: const Text('Streak'),
          children: [
            Padding(
              padding: Styles.horizontalBodyPadding.add(const EdgeInsets.symmetric(vertical: 12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('A day counts when', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  PlatformSegmentedControl<int>(
                    segments: [
                      for (var n = 1; n < tasksOn; n++) (n, n == 1 ? '1 task' : '$n'),
                      (tasksOn, 'All'),
                    ],
                    selected: streakTasks,
                    showSelectedIcon: false,
                    expandedInsets: EdgeInsets.zero,
                    onChanged: (n) => _change(
                      ref,
                      (notifier) => notifier.setStreakTasks(n == tasksOn ? null : n),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      if (streakTasks == tasksOn && tasksOn > 1)
                        'All $tasksOn of your tasks must be done.'
                      else if (streakTasks == 1)
                        'Any one of your tasks keeps the streak going.'
                      else
                        'At least $streakTasks of your $tasksOn tasks must be done.',
                      if (doneToday != null && doneToday >= streakTasks)
                        'Today: $doneToday done, so today counts.'
                      else if (doneToday != null)
                        "Today: $doneToday of $streakTasks, the day doesn't count yet.",
                    ].join(' '),
                    style: TextTheme.of(context).bodySmall
                        ?.copyWith(color: ColorScheme.of(context).onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: Styles.bodySectionPadding,
          child: Text(
            'Changes apply from today. Days already settled keep their streak and freezes.',
            style: TextTheme.of(context).bodySmall
                ?.copyWith(color: ColorScheme.of(context).onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// A daily task: a switch, and a stepper for its target while it's on.
class const _TaskTile({
  required final DailyTask task,
  required final DailyGoals goals,
  required final VoidCallback onToggle,
  required final ValueChanged<int> onTarget,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final on = goals.isOn(task);
    final target = goals.target(task);
    // The last task on can't be turned off.
    final canToggle = !on || goals.tasksOn.length > 1;
    final choices = switch (task) {
      DailyTask.puzzle => null,
      DailyTask.play => kDailyGamesChoices,
      DailyTask.review => kDailyReviewsChoices,
      DailyTask.study => kDailyStudyMinutesChoices,
    };
    return ListTile(
      title: Text(switch (task) {
        DailyTask.puzzle => 'Puzzle of the day',
        DailyTask.play => 'Play',
        DailyTask.review => 'Review',
        DailyTask.study => 'Study',
      }),
      subtitle: Text(
        !on
            ? 'Off'
            : switch (task) {
                DailyTask.puzzle => "Lichess's daily puzzle",
                DailyTask.play => 'Games played to the end',
                DailyTask.review => 'Moves tagged or games reviewed',
                DailyTask.study => 'Minutes in studies',
              },
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (on && choices != null)
            _TargetStepper(
              label: switch (task) {
                DailyTask.play => target == 1 ? '1 game' : '$target games',
                DailyTask.study => '$target min',
                _ => '$target',
              },
              onDecrement: choices.indexOf(target) > 0
                  ? () => onTarget(choices[choices.indexOf(target) - 1])
                  : null,
              onIncrement: choices.indexOf(target) < choices.length - 1
                  ? () => onTarget(choices[choices.indexOf(target) + 1])
                  : null,
            ),
          Switch.adaptive(
            value: on,
            onChanged: canToggle ? (_) => onToggle() : null,
            padding: const EdgeInsets.only(left: 8.0),
          ),
        ],
      ),
    );
  }
}

/// − value + for a daily target; a null callback dims its button at the limit.
class const _TargetStepper({
  required final String label,
  required final VoidCallback? onDecrement,
  required final VoidCallback? onIncrement,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final divider = BorderSide(color: scheme.outlineVariant);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onDecrement,
            child: SizedBox.square(
              dimension: 32,
              child: Icon(
                Icons.remove,
                size: 16,
                semanticLabel: 'Less',
                color: onDecrement == null ? scheme.outlineVariant : scheme.onSurface,
              ),
            ),
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 56),
            height: 32,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              border: Border(left: divider, right: divider),
            ),
            child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          InkWell(
            onTap: onIncrement,
            child: SizedBox.square(
              dimension: 32,
              child: Icon(
                Icons.add,
                size: 16,
                semanticLabel: 'More',
                color: onIncrement == null ? scheme.outlineVariant : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
