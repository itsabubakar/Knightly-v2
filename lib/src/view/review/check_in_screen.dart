import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The midweek check-in, opened from its Wednesday notification: the focus so far this week
/// against its usual pace, how the plan is going, and the week's cases so far.
class const CheckInScreen({super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const CheckInScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Midweek check-in')),
      body: switch (ref.watch(checkInProvider)) {
        AsyncData(value: final data?) => ListView(
          padding: const EdgeInsets.all(16.0),
          children: [
            Text(
              '${tagList.byId(data.focusTag)?.label ?? data.focusTag},\nso far.',
              style: TextStyle(fontFamily: Mono.serif, fontSize: 30, color: scheme.onSurface),
            ),
            const SizedBox(height: 8.0),
            Row(
              children: [
                Text(
                  '${data.soFar}',
                  key: const ValueKey('check-in-so-far'),
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 54, color: scheme.primary),
                ),
                const SizedBox(width: 14.0),
                Expanded(
                  child: Text(
                    'this week\nusually ${data.usualByNow.toStringAsFixed(1)} by now',
                    style: muted,
                  ),
                ),
              ],
            ),
            if (data.plan case final plan?) ...[
              const SizedBox(height: 16.0),
              const ListSectionHeader(title: Text('Your plan')),
              if (plan.redoPlanned > 0)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Redo sessions'),
                  trailing: Text('${plan.redoDone} of ${plan.redoPlanned}'),
                ),
              if (plan.puzzleTarget case final target?)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Puzzles'),
                  trailing: Text('${plan.puzzles} of $target'),
                ),
            ],
            const SizedBox(height: 16.0),
            const ListSectionHeader(title: Text("This week's cases")),
            if (data.cases.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child: Text('None tagged yet this week.', style: muted),
              ),
            for (final c in data.cases)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('vs ${c.opponent} · move ${(c.ply + 1) ~/ 2} · ${c.san}'),
                subtitle: Text(DateFormat.EEEE().format(c.playedAt)),
                trailing: const Icon(Icons.chevron_right),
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
        ),
        AsyncData() => const Center(child: Text('No focus this week yet: do a weekly review.')),
        AsyncError() => const Center(child: Text('Could not load your week.')),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }
}
