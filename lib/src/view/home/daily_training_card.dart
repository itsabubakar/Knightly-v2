import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_angle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_providers.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_theme.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/model/study/study_controller.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_screen.dart';
import 'package:lichess_mobile/src/view/review/pattern_screen.dart';
import 'package:lichess_mobile/src/view/settings/training_goals_screen.dart';
import 'package:lichess_mobile/src/view/study/study_list_screen.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/view/user/game_history_screen.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// Home's daily training: the puzzle of the day, a game, a game reviewed and a study session,
/// checked off on their own as they're done. Each opens where it's done.
class const DailyTrainingCard({super.key}) extends ConsumerWidget {
  /// Opens [route], and syncs the progression once back (a puzzle or a review done there).
  Future<void> _open(BuildContext context, WidgetRef ref, Route<dynamic> route) async {
    await Navigator.of(context).pushHidingTabBar(route);
    await ref.read(progressionProvider.notifier).refresh();
  }

  Future<void> _start(BuildContext context, WidgetRef ref, DailyTask task) async {
    switch (task) {
      case DailyTask.puzzle:
        try {
          final puzzle = await ref.read(dailyPuzzleProvider.future);
          if (!context.mounted) return;
          await _open(
            context,
            ref,
            PuzzleScreen.buildRoute(angle: const PuzzleTheme(PuzzleThemeKey.mix), puzzle: puzzle),
          );
        } catch (_) {
          if (context.mounted) {
            showSnackBar(context, 'Could not load the puzzle of the day.', type: .error);
          }
        }
      case DailyTask.play:
        ref.read(currentBottomTabProvider.notifier).state = BottomTab.play;
      case DailyTask.review:
        final isOnline = ref.read(connectivityChangesProvider).value?.isOnline ?? false;
        await Navigator.of(context).push(GameHistoryScreen.buildRoute(isOnline: isOnline));
        await ref.read(progressionProvider.notifier).refresh();
      case DailyTask.study:
        // As the Learn menu's Study: back to the study last opened, else the list to pick one.
        final lastStudy = ref.read(lastStudyProvider);
        await _open(
          context,
          ref,
          lastStudy == null
              ? StudyListScreen.buildRoute()
              : StudyScreen.buildRoute((id: lastStudy.id, initialChapter: null)),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(dailyTrainingProvider).value;
    if (tasks == null) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    // The first time: how much the user wants to train.
    if (!ref.watch(dailyGoalsChosenProvider)) return const _GoalsQuestion();
    final done = tasks.where((task) => task.isDone).length;
    // The week's plan (from the weekly review): the focus's puzzles, and its positions to redo.
    final plan = ref.watch(planTodayProvider).value;
    ref.watch(tagListProvider);
    final focusLabel = plan == null
        ? null
        : ref.read(tagListProvider.notifier).byId(plan.focusTag)?.label ?? plan.focusTag;
    final themes = plan == null ? const <PuzzleThemeKey>[] : kTagPuzzleThemes[plan.focusTag] ?? [];
    return ListSection(
      margin: EdgeInsets.zero,
      header: const Text("Today's training"),
      headerTrailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(done == tasks.length ? 'All done!' : '$done/${tasks.length} done'),
          const SizedBox(width: 12.0),
          GestureDetector(
            key: const ValueKey('daily-goals-edit'),
            onTap: () => showDailyGoalsSheet(context),
            child: Text(
              'Edit',
              style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      children: [
        for (final task in tasks)
          ListTile(
            key: ValueKey('daily-${task.task.name}'),
            // A circle, filled with ink and checked once done.
            leading: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: task.isDone ? scheme.onSurface : null,
                border: Border.all(color: scheme.onSurface, width: 1.5),
              ),
              child: task.isDone ? Icon(Icons.check, size: 14, color: scheme.surface) : null,
            ),
            title: Text(
              switch (task.task) {
                DailyTask.puzzle => 'Puzzle of the day',
                DailyTask.play => task.target == 1 ? 'Play a game' : 'Play ${task.target} games',
                DailyTask.review =>
                  task.target == 1 ? 'Review a game' : 'Review ${task.target} times',
                DailyTask.study => 'Study for ${task.target} minutes',
              },
              style: TextStyle(
                fontWeight: FontWeight.w600,
                decoration: task.isDone ? TextDecoration.lineThrough : null,
                decorationColor: scheme.outline,
                color: task.isDone ? scheme.onSurfaceVariant : null,
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (task.task) {
                  DailyTask.puzzle => task.isDone ? 'Solved' : "Lichess's puzzle of the day",
                  DailyTask.play =>
                    task.isDone
                        ? '${task.done} today'
                        : task.done > 0
                        ? '${task.done}/${task.target} today'
                        : 'Any game, played to the end',
                  DailyTask.review =>
                    task.isDone
                        ? 'Done'
                        : task.target > 1
                        ? '${task.done}/${task.target}: tag moves or review your games to the end'
                        : 'Tag a move or review one of your games to the end',
                  DailyTask.study => '${task.done}/${task.target} min in studies',
                }),
                // The minutes studied, as a thin cobalt bar.
                if (task.task == DailyTask.study && !task.isDone)
                  Padding(
                    padding: const EdgeInsets.only(top: 6.0),
                    child: SizedBox(
                      width: 120,
                      child: LinearProgressIndicator(
                        value: task.done / task.target,
                        minHeight: 2,
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                  ),
              ],
            ),
            trailing: task.isDone ? null : Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () => _start(context, ref, task.task),
            onLongPress: () => showDailyGoalsSheet(context),
          ),
        if (plan != null && plan.puzzlesTarget != null)
          ListTile(
            key: const ValueKey('daily-plan-puzzles'),
            leading: _Check(done: plan.puzzlesToday >= plan.puzzlesTarget!),
            title: Text(
              'Focus puzzles · ${plan.puzzlesToday.clamp(0, plan.puzzlesTarget!)} of '
              '${plan.puzzlesTarget}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              themes.isEmpty
                  ? 'Your plan for $focusLabel'
                  : themes.map((t) => t.l10n(context.l10n).name).join(', '),
            ),
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () => Navigator.of(context).pushHidingTabBar(
              PuzzleScreen.buildRoute(angle: PuzzleTheme(themes.firstOrNull ?? PuzzleThemeKey.mix)),
            ),
          ),
        if (plan != null && plan.redoDay)
          ListTile(
            key: const ValueKey('daily-plan-redo'),
            leading: _Check(done: plan.redoneToday),
            title: Text('Redo $focusLabel', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              plan.focusCardIds.isEmpty
                  ? 'No positions of it yet'
                  : '${plan.focusCardIds.length} '
                        '${plan.focusCardIds.length == 1 ? 'position' : 'positions'} · your plan',
            ),
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            enabled: plan.focusCardIds.isNotEmpty,
            onTap: () => Navigator.of(context).pushHidingTabBar(
              TrainingSessionScreen.buildRoute(
                title: focusLabel ?? 'Your focus',
                cardIds: plan.focusCardIds.toIList(),
              ),
            ),
          ),
      ],
    );
  }
}

/// A circle, filled with ink and checked once done.
class const _Check({required final bool done}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? scheme.onSurface : null,
        border: Border.all(color: scheme.onSurface, width: 1.5),
      ),
      child: done ? Icon(Icons.check, size: 14, color: scheme.surface) : null,
    );
  }
}

/// Today's training the first time: how much the user wants to train each day, one tap per
/// intensity, or their own goals in the sheet.
class const _GoalsQuestion() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final current = ref.watch(dailyGoalsProvider).preset ?? DailyGoalsPreset.regular;
    Future<void> choose(DailyGoalsPreset preset) async {
      await ref.read(dailyGoalsProvider.notifier).setPreset(preset);
      await ref.read(dailyGoalsChosenProvider.notifier).markChosen();
      await ref.read(progressionProvider.notifier).recalculate();
    }

    return ListSection(
      margin: EdgeInsets.zero,
      header: const Text("Today's training"),
      headerTrailing: const Text('New'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4.0, 8.0, 4.0, 4.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'How much will you train each day?',
                style: TextStyle(fontFamily: Mono.serif, fontSize: 19, color: scheme.onSurface),
              ),
              const SizedBox(height: 2.0),
              Text(
                'Pick one to start. You can change it any time from this card.',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        for (final (preset, label, detail, time) in const [
          (
            DailyGoalsPreset.light,
            'Light',
            'Puzzle of the day, 1 game, 10 min of study',
            '~20 min',
          ),
          (
            DailyGoalsPreset.regular,
            'Regular',
            'Puzzle, 1 game, 1 review, 20 min of study',
            '~45 min',
          ),
          (
            DailyGoalsPreset.serious,
            'Serious',
            'Puzzle, 3 games, 2 reviews, 45 min of study',
            '~2 h',
          ),
        ])
          // The suggestion: a cobalt edge on a light fill (its own surface, for the ripple).
          Material(
            color: preset == current
                ? scheme.primaryContainer.withValues(alpha: 0.5)
                : Colors.transparent,
            shape: Border(
              left: BorderSide(
                color: preset == current ? scheme.primary : Colors.transparent,
                width: 3,
              ),
            ),
            child: ListTile(
              key: ValueKey('goals-${preset.name}'),
              leading: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: preset == current ? scheme.primary : scheme.onSurface,
                    width: 1.5,
                  ),
                ),
              ),
              title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(detail),
              trailing: Text(time, style: TextStyle(color: scheme.onSurfaceVariant)),
              onTap: () => choose(preset),
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const ValueKey('goals-own'),
            onPressed: () async {
              await ref.read(dailyGoalsChosenProvider.notifier).markChosen();
              if (context.mounted) await showDailyGoalsSheet(context);
            },
            child: const Text('Set my own goals →'),
          ),
        ),
      ],
    );
  }
}
