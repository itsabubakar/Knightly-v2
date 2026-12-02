import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/reviewed_games_screen.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// Game insights on Progress: the headline of the last 30 days and the moves waiting for a tag,
/// with the way into the insights and the reviewed games.
///
/// Shows nothing when signed out.
class const ReviewCard({super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(authControllerProvider) == null) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final data = ref.watch(insightsProvider(lastDays(30, DateTime.now()))).value;
    final toTag = ref.watch(movesToTagProvider).value?.length ?? 0;
    final top = data?.headline;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Game insights', style: Styles.sectionTitle),
            const SizedBox(height: 8.0),
            Text(
              top == null
                  ? 'Tag the moves that went wrong in your games: your patterns come together here.'
                  : '${tagList.byId(top.tagId)?.label ?? top.tagId}: ${top.moves} '
                        '${top.moves == 1 ? 'move' : 'moves'} in the last 30 days.',
              style: TextStyle(
                fontFamily: top == null ? null : Mono.serif,
                fontSize: top == null ? null : 18,
                color: top == null ? scheme.onSurfaceVariant : scheme.onSurface,
              ),
            ),
            if (toTag > 0) ...[
              const SizedBox(height: 6.0),
              Text(
                '$toTag ${toTag == 1 ? 'move' : 'moves'} to tag',
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 12.0),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('open-insights'),
                    icon: const Icon(Symbols.insights),
                    label: const Text('Open insights'),
                    onPressed: () => Navigator.of(context).push(InsightsScreen.buildRoute()),
                  ),
                ),
                const SizedBox(width: 8.0),
                OutlinedButton.icon(
                  icon: const Icon(Symbols.rate_review),
                  label: const Text('Reviewed'),
                  onPressed: () => Navigator.of(context).push(ReviewedGamesScreen.buildRoute()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
