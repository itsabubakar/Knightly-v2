import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/to_tag_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// "up from 5", "down from 9", "as many as".
String _change(int now, int before) => now > before
    ? 'up from $before'
    : now < before
    ? 'down from $before'
    : 'as many as before';

/// "11 moves in 9 games, up from 5".
String _summary(PatternStat top) =>
    '${top.moves} ${top.moves == 1 ? 'move' : 'moves'} in ${top.games} '
    '${top.games == 1 ? 'game' : 'games'}, ${_change(top.moves, top.previousMoves)}';

/// Game insights on Progress, the one way into them: the pattern of the last 30 days, the focus of
/// the weekly review, the work waiting (moves to tag) and the games reviewed.
///
/// Shows nothing when signed out.
class const ReviewCard({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(authControllerProvider) == null) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    String label(String id) => tagList.byId(id)?.label ?? id;
    final data = ref.watch(insightsProvider(lastDays(30, DateTime.now()))).value;
    final toTag = ref.watch(movesToTagProvider).value?.length ?? 0;
    final focus = ref.watch(currentFocusProvider).value;
    final focusCounts = ref.watch(weeklyReviewProvider).value?.focusCounts;
    final top = data?.headline;
    final reviewed = data?.games.length ?? 0;
    final focusStat = focus?.focusTag == null
        ? null
        : data?.mistakes.where((p) => p.tagId == focus!.focusTag).firstOrNull;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The section rule above, like the other sections of Progress.
        ListSectionHeader(
          title: const Text('Game insights'),
          trailing: Text('30 days', style: muted),
        ),
        const SizedBox(height: 6.0),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text(
                top == null
                    ? 'Your patterns come together here.'
                    : patternHeadline(label(top.tagId), top),
                key: const ValueKey('insights-card-headline'),
                style: TextStyle(fontFamily: Mono.serif, fontSize: 19, color: scheme.onSurface),
              ),
            ),
            if (top != null)
              SizedBox(width: 92.0, height: 22.0, child: Sparkline(values: top.weekly)),
          ],
        ),
        if (top != null)
          Padding(
            padding: const EdgeInsets.only(top: 4.0),
            child: Text(
              [
                _summary(top),
                if (top.mainPhase case final phase?) 'mostly in the ${phase.label.toLowerCase()}',
              ].join(' · '),
              style: muted,
            ),
          ),
        const SizedBox(height: 8.0),
        // The focus of the weekly review, in cobalt.
        if (focus?.focusTag case final focusTag?)
          _CardRow(
            key: const ValueKey('insights-card-focus'),
            icon: Icons.track_changes_outlined,
            color: scheme.primary,
            title: 'Your focus · ${label(focusTag)}',
            detail: [
              if (focusCounts != null)
                '${focusCounts.thisWeek} this week, ${_change(focusCounts.thisWeek, focusCounts.weekBefore).replaceFirst(' before', '')}',
              if (focus?.rule case final rule?) 'rule: $rule',
            ].join(' · '),
            trailing: focusStat == null
                ? null
                : SizedBox(
                    width: 64.0,
                    height: 18.0,
                    child: Sparkline(values: focusStat.weekly, color: scheme.primary),
                  ),
            onTap: () => Navigator.of(context).push(InsightsScreen.buildRoute()),
          ),
        if (toTag > 0)
          _CardRow(
            key: const ValueKey('insights-card-to-tag'),
            icon: Icons.sell_outlined,
            title: '$toTag ${toTag == 1 ? 'move' : 'moves'} to tag',
            detail: top == null
                ? 'Mistakes the analysis found in your recent games'
                : 'The analysis flagged them. What went wrong?',
            onTap: () => Navigator.of(context).push(ToTagScreen.buildRoute()),
          ),
        if (reviewed > 0)
          _CardRow(
            key: const ValueKey('insights-card-reviewed'),
            icon: Icons.check,
            title: '$reviewed ${reviewed == 1 ? 'game' : 'games'} reviewed',
            detail: 'Their tags and tagged moves, game by game',
            // The Games tab.
            onTap: () => Navigator.of(context).push(InsightsScreen.buildRoute(initialTab: 2)),
          ),
        const SizedBox(height: 8.0),
        OutlinedButton(
          key: const ValueKey('open-insights'),
          onPressed: () => Navigator.of(
            context,
          ).push(top == null && toTag > 0 ? ToTagScreen.buildRoute() : InsightsScreen.buildRoute()),
          child: Text(top == null && toTag > 0 ? 'Start with the moves to tag' : 'Open insights'),
        ),
      ],
    );
  }
}

/// A row of the card: an icon, a title and a detail, and what it opens.
class const _CardRow({
  required final IconData icon,
  required final String title,
  required final String detail,
  required final VoidCallback onTap,
  final Color? color,
  final Widget? trailing,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(
        title,
        style: TextStyle(fontWeight: FontWeight.w600, color: color),
      ),
      subtitle: Text(detail),
      trailing: trailing ?? const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
