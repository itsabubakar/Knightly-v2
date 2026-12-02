import 'package:collection/collection.dart';
import 'package:flutter_riverpod/experimental/mutation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/account_repository.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/progression/levels.dart';
import 'package:lichess_mobile/src/model/progression/monthly_report.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart';
import 'package:lichess_mobile/src/model/user/user_repository_providers.dart';
import 'package:lichess_mobile/src/network/connectivity.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/account/account_menu.dart';
import 'package:lichess_mobile/src/view/account/rating_pref_aware.dart';
import 'package:lichess_mobile/src/view/auth/sign_in_error.dart';
import 'package:lichess_mobile/src/view/auth/sign_in_options.dart';
import 'package:lichess_mobile/src/view/progress/achievements_section.dart';
import 'package:lichess_mobile/src/view/progress/monthly_report_screen.dart';
import 'package:lichess_mobile/src/view/progress/streak_strip.dart';
import 'package:lichess_mobile/src/view/review/review_card.dart';
import 'package:lichess_mobile/src/view/review/weekly_review_screen.dart';
import 'package:lichess_mobile/src/view/settings/training_goals_screen.dart';
import 'package:lichess_mobile/src/view/study_tracker/study_tracker_screen.dart';
import 'package:lichess_mobile/src/view/user/user_stats_section.dart';
import 'package:lichess_mobile/src/widgets/haptic_refresh_indicator.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

/// The Progress tab (Minimal Mono): the level and its title with the bar to the next level, the
/// streak, this week's study and analysis time, the next achievement, the reviews and the rating
/// history. No levels ladder: a new title gets a celebration instead.
class const ProgressTabScreen({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authUser = ref.watch(authControllerProvider);
    final account = ref.watch(accountProvider).value;
    final isOnline = ref.watch(isDeviceOnlineProvider);
    final signInState = ref.watch(signInMutation);
    ref.listen(signInMutation, (_, next) => showSignInErrorSnackBar(context, next));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop) {
          ref.read(currentBottomTabProvider.notifier).state = BottomTab.home;
        }
      },
      child: PlatformScaffold(
        appBar: const PlatformAppBar(
          title: Text('Progress'),
          centerTitle: false,
          actions: [AccountMenuButton()],
        ),
        body: authUser == null
            ? Padding(
                padding: Styles.bodySectionPadding,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Sign in to see your level, streak and progress.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16.0),
                    FilledButton(
                      onPressed: isOnline && signInState is! MutationPending
                          ? () => showSignInOptions(context, ref)
                          : null,
                      child: Text(context.l10n.signIn),
                    ),
                  ],
                ),
              )
            : HapticRefreshIndicator(
                onRefresh: () async {
                  try {
                    await Future.wait([
                      ref.read(progressionProvider.notifier).refresh(),
                      ref.refresh(accountProvider.future),
                      ref.refresh(userRatingHistoryProvider(authUser.user.id).future),
                    ]);
                  } catch (_) {
                    // Each section shows its own error.
                  }
                },
                child: ListView(
                  controller: progressScrollController,
                  children: [
                    const _TitleBlock(),
                    const _StreakBlock(),
                    const _WeekBlock(),
                    const _NextAchievement(),
                    const WeeklyReviewEntry(),
                    const MonthlyReportsSection(),
                    const Padding(padding: Styles.bodySectionPadding, child: ReviewCard()),
                    if (account != null)
                      Padding(
                        padding: Styles.bodySectionPadding,
                        child: RatingPrefAware(
                          orElse: const _GamesBySpeedThisMonth(),
                          child: RatingHistoryCard(user: account),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// With ratings hidden, in place of the rating history: this month's games by speed.
class const _GamesBySpeedThisMonth() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final activity = ref.watch(monthActivityProvider((year: now.year, month: now.month))).value;
    if (activity == null || activity.games == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListSectionHeader(
          title: const Text('Games by speed this month'),
          trailing: Text('${activity.games}'),
        ),
        StatStrip(
          stats: [
            for (final MapEntry(key: speed, value: games) in activity.gamesBySpeed.entries)
              (value: '$games', label: speed.label(context.l10n)),
          ],
        ),
      ],
    );
  }
}

/// The level in large serif, its title, the XP bar to the next level and the next title.
class const _TitleBlock() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progression = ref.watch(progressionProvider).value;
    if (progression == null) return const SizedBox(height: 120);
    final level = progression.level;
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final nextTitleLevel = (level.number ~/ kLevelsPerTitle + 1) * kLevelsPerTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'LEVEL',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
              color: scheme.onSurfaceVariant,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${level.number}',
                style: TextStyle(
                  fontFamily: Mono.serif,
                  fontSize: 72,
                  height: 1.0,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(width: 14.0),
              Expanded(
                child: Text(
                  level.title,
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 24, color: scheme.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12.0),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${level.totalXp - level.startXp} / ${level.nextLevelXp - level.startXp} XP',
                  style: muted,
                ),
              ),
              Text('${level.xpToNextLevel} to Level ${level.number + 1}', style: muted),
            ],
          ),
          const SizedBox(height: 6.0),
          LinearProgressIndicator(
            value: level.progress,
            minHeight: 2,
            borderRadius: BorderRadius.zero,
          ),
          const SizedBox(height: 10.0),
          Text(
            'Next title at level $nextTitleLevel: ${levelTitle(nextTitleLevel)}.',
            style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
          ),
        ],
      ),
    );
  }
}

/// The streak: the last 7 days, and the freezes left.
class const _StreakBlock() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progression = ref.watch(progressionProvider).value;
    if (progression == null) return const SizedBox.shrink();
    final streak = progression.currentStreak;
    final freezes = progression.streakFreezes;
    final goals = ref.watch(dailyGoalsProvider);
    return Padding(
      padding: Styles.bodySectionPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListSectionHeader(
            title: Text(streak == 1 ? 'Streak · 1 day' : 'Streak · $streak days'),
            trailing: Text(
              freezes == 0
                  ? 'No freeze left'
                  : freezes == 1
                  ? '1 freeze left'
                  : '$freezes freezes left',
            ),
          ),
          const SizedBox(height: 8.0),
          StreakStrip(days: progression.lastWeek),
          const SizedBox(height: 4.0),
          // What a day needs to count, and the goals in a line.
          ListTile(
            key: const ValueKey('streak-rule'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              goals.tasksForStreak == goals.tasksOn.length && goals.tasksOn.length > 1
                  ? 'A day counts with all ${goals.tasksOn.length} tasks'
                  : goals.tasksForStreak == 1
                  ? 'A day counts with 1 task'
                  : 'A day counts with ${goals.tasksForStreak} tasks',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(dailyGoalsSummary(goals)),
            trailing: TextButton(
              onPressed: () => showDailyGoalsSheet(context),
              child: const Text('Change'),
            ),
          ),
        ],
      ),
    );
  }
}

/// This week's study and analysis time, the all-time totals in the header.
class const _WeekBlock() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final week = ref.watch(weeklyStudyProvider).value;
    final progression = ref.watch(progressionProvider).value;
    if (week == null) return const SizedBox.shrink();
    return Padding(
      padding: Styles.bodySectionPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListSectionHeader(
            title: const Text('This week'),
            trailing: progression != null
                ? Text(
                    'all time ${formatStudyTime(progression.studyTime)} · '
                    '${formatStudyTime(progression.analysisTime)}',
                  )
                : null,
          ),
          StatStrip(
            stats: [
              (value: formatStudyTime(week.study), label: 'study'),
              (value: formatStudyTime(week.analysis), label: 'analysis'),
            ],
          ),
        ],
      ),
    );
  }
}

/// The achievements earned, and the next one to get; the row opens them all.
class const _NextAchievement() extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progression = ref.watch(progressionProvider).value;
    if (progression == null) return const SizedBox.shrink();
    final achievements = progression.achievements;
    final earned = achievements.where((a) => a.earnedAt != null).length;
    // The closest to being earned.
    final next = achievements
        .where((a) => a.earnedAt == null && a.achievement.metric.isMeasured)
        .sortedBy<num>((a) => -(a.current / a.achievement.target))
        .firstOrNull;
    return ListSection(
      header: const Text('Achievements'),
      headerTrailing: Text('$earned of ${achievements.length}'),
      children: [
        ListTile(
          leading: Icon(
            next != null ? achievementIcon(next.achievement.category) : Icons.emoji_events,
          ),
          title: Text(next != null ? 'Next: ${next.achievement.name}' : 'All achievements'),
          subtitle: next != null
              ? Text(
                  '${next.achievement.description} · '
                  '${next.current.clamp(0, next.achievement.target)} / ${next.achievement.target}',
                )
              : null,
          trailing: Icon(Icons.chevron_right, color: ColorScheme.of(context).outline),
          onTap: () => Navigator.of(context).push(
            buildScreenRoute<void>(
              screen: PlatformScaffold(
                appBar: const PlatformAppBar(title: Text('Achievements')),
                body: ListView(
                  children: const [
                    Padding(padding: Styles.bodySectionPadding, child: AchievementsSection()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
