import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/game/exported_game.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/view/study_tracker/study_tracker_screen.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// The top of the Home dashboard, under the greeting: today's games, the streak, the level and its XP, and
/// this week's study and analysis time (no rating: a day's rating change is noise).
class const TodayCard({
  required final AsyncValue<IList<LightExportedGameWithPov>> recentGames,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final week = ref.watch(weeklyStudyProvider).value;
    final progression = ref.watch(progressionProvider).value;
    final now = DateTime.now();
    // The recent games are the latest few only: enough for a day of play.
    final todayGames = (recentGames.value ?? const IListConst<LightExportedGameWithPov>([])).where((
      g,
    ) {
      final playedAt = g.game.lastMoveAt.toLocal();
      final isFinished = g.game.status != .created && g.game.status != .started;
      return isFinished &&
          playedAt.year == now.year &&
          playedAt.month == now.month &&
          playedAt.day == now.day;
    }).toList();

    final caption = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.6,
    );
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5);
    final level = progression?.level;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Three numbers between an ink rule and a hairline.
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: scheme.onSurface),
              bottom: BorderSide(color: scheme.outlineVariant),
            ),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _TodayStat(
                    // A dash until known.
                    value: Text(recentGames.hasValue ? '${todayGames.length}' : '–'),
                    label: todayGames.length == 1 ? 'game today' : 'games today',
                  ),
                ),
                VerticalDivider(width: 1, color: scheme.outlineVariant),
                Expanded(
                  child: _TodayStat(
                    value: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(progression != null ? '${progression.currentStreak}' : '–'),
                        // The freezes left, by a snowflake.
                        if ((progression?.streakFreezes ?? 0) > 0) ...[
                          const SizedBox(width: 6.0),
                          Icon(Symbols.ac_unit, size: 14, color: scheme.onSurfaceVariant),
                          Text(
                            '${progression!.streakFreezes}',
                            style: muted.copyWith(
                              fontFamily: Mono.sans,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                    label: 'day streak',
                  ),
                ),
                VerticalDivider(width: 1, color: scheme.outlineVariant),
                Expanded(
                  child: _TodayStat(
                    value: Text(level != null ? '${level.number}' : '–'),
                    label: 'level',
                  ),
                ),
              ],
            ),
          ),
        ),
        if (progression != null && level != null) ...[
          const SizedBox(height: 12.0),
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: level.title,
                        style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
                      ),
                      TextSpan(
                        text:
                            ' · ${level.totalXp - level.startXp} / '
                            '${level.nextLevelXp - level.startXp} XP',
                      ),
                    ],
                  ),
                  style: muted,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text('+${progression.xpToday} today', style: muted),
            ],
          ),
          const SizedBox(height: 6.0),
          LinearProgressIndicator(
            value: level.progress,
            minHeight: 2,
            borderRadius: BorderRadius.zero,
          ),
        ],
        // This week: the studies and the analysis board, apart.
        if (week != null) ...[
          const SizedBox(height: 12.0),
          Row(
            children: [
              Text('THIS WEEK', style: caption),
              const Spacer(),
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Study '),
                    TextSpan(
                      text: formatStudyTime(week.study),
                      style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
                    ),
                    const TextSpan(text: ' · Analysis '),
                    TextSpan(
                      text: formatStudyTime(week.analysis),
                      style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                style: muted,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A number of the Today card, in the serif, over its label.
class const _TodayStat({required final Widget value, required final String label})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12.0, 12.0, 8.0, 11.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DefaultTextStyle.merge(
            style: TextStyle(
              fontFamily: Mono.serif,
              fontSize: 30,
              height: 1.0,
              color: scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            child: value,
          ),
          const SizedBox(height: 4.0),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}
