import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/progression/levels.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/view/progress/achievements_section.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the [celebrations] one after the other: an ordinary level-up as a short sheet, a new
/// title (every 10 levels) and an achievement as a dialog.
Future<void> showCelebrations(BuildContext context, Iterable<Celebration> celebrations) async {
  for (final celebration in celebrations) {
    if (!context.mounted) return;
    if (celebration case LevelUp(:final level) when !isNewTitleLevel(level)) {
      await showAdaptiveBottomSheet<void>(
        context: context,
        showDragHandle: true,
        // Light: quieter than a new title.
        barrierColor: Colors.black.withValues(alpha: 0.18),
        builder: (_) => LevelUpSheet(level: level),
      );
    } else {
      await showAdaptiveDialog<void>(
        context: context,
        builder: (context) => CelebrationDialog(celebration),
      );
    }
  }
}

/// A ring with something in it: a level's Roman numeral, an achievement's icon.
class const _Ring({required final Widget child, required final Color color, final double size = 88})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
      ),
      child: child,
    );
  }
}

/// An ordinary level-up: the level's numeral in an ink ring, "+1 streak freeze", the XP bar for
/// the next level and the next title.
class const LevelUpSheet({required final int level, super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final progression = ref.watch(progressionProvider).value?.level;
    final nextTitleLevel = (level ~/ kLevelsPerTitle + 1) * kLevelsPerTitle;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24.0, 0.0, 24.0, 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: _Ring(
                size: 64,
                color: scheme.onSurface,
                child: Text(
                  romanNumeral(level),
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
                ),
              ),
            ),
            const SizedBox(height: 12.0),
            Text(
              'Level $level',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: Mono.serif, fontSize: 26, color: scheme.onSurface),
            ),
            Text('+1 streak freeze', textAlign: TextAlign.center, style: muted),
            if (progression != null && progression.number == level) ...[
              const SizedBox(height: 16.0),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${progression.totalXp - progression.startXp} / '
                      '${progression.nextLevelXp - progression.startXp} XP',
                      style: muted,
                    ),
                  ),
                  Text('Next title at level $nextTitleLevel', style: muted),
                ],
              ),
              const SizedBox(height: 6.0),
              LinearProgressIndicator(
                value: progression.progress,
                minHeight: 2,
                borderRadius: BorderRadius.zero,
              ),
            ],
            const SizedBox(height: 20.0),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A new title (every 10 levels) or an achievement earned.
class const CelebrationDialog(final Celebration celebration, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final (Widget inRing, String overline, String title, String text) = switch (celebration) {
      LevelUp(:final level) => (
        Text(
          romanNumeral(level),
          style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.primary),
        ),
        'NEW TITLE · LEVEL $level',
        levelTitle(level),
        [
          '+1 streak freeze',
          'Next title at level ${level + kLevelsPerTitle}: ${levelTitle(level + kLevelsPerTitle)}',
        ].join('\n'),
      ),
      AchievementEarned(:final achievement) => (
        Icon(achievementIcon(achievement.category), color: scheme.primary, size: 40),
        'ACHIEVEMENT',
        achievement.name,
        [
          achievement.description,
          if (achievement.xp > 0) '+${achievement.xp} XP',
          if (achievement.awardsFreeze) '+1 streak freeze',
        ].join(' · '),
      ),
    };
    return Dialog(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24.0, 28.0, 24.0, 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: _Ring(color: scheme.primary, child: inRing),
            ),
            const SizedBox(height: 16.0),
            Text(
              overline,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4.0),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: Mono.serif, fontSize: 34, color: scheme.onSurface),
            ),
            const SizedBox(height: 8.0),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20.0),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }
}
