import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/scouting/scout_controller.dart';
import 'package:lichess_mobile/src/model/scouting/scouting.dart';
import 'package:lichess_mobile/src/model/user/user.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_segmented_control.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

/// About how long the phone's quick pass takes on a game.
const _kPhoneSecondsPerGame = 12;

/// Opens a scout of [user]: the setup sheet, then the report.
Future<void> openScout(BuildContext context, LightUser user) async {
  final navigator = Navigator.of(context);
  final settings = await showScoutSetupSheet(context, user);
  if (settings == null) return;
  await navigator.push(ScoutScreen.buildRoute(user));
}

/// The scout setup: how many games, which time control, where the accuracy comes from. Returns
/// the settings chosen (and saved), or null when dismissed.
Future<ScoutSettings?> showScoutSetupSheet(BuildContext context, LightUser user) =>
    showAdaptiveBottomSheet<ScoutSettings>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (_) => ScoutSetupSheet(user: user),
    );

class const ScoutSetupSheet({required final LightUser user, super.key})
    extends ConsumerStatefulWidget {
  @override
  ConsumerState<ScoutSetupSheet> createState() => _ScoutSetupSheetState();
}

class _ScoutSetupSheetState() extends ConsumerState<ScoutSetupSheet> {
  late ScoutSettings settings = ref.read(scoutSettingsProvider);

  void _change(ScoutSettings changed) => setState(() => settings = changed);

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final hint = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final phoneIndex = kScoutPhoneGamesChoices.indexOf(settings.phoneGames);
    final phoneMinutes = (settings.phoneGames * _kPhoneSecondsPerGame / 60).round();

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Scout ${widget.user.name}',
              style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
            ),
            const SizedBox(height: 16.0),
            const Text('Games', style: Styles.bold),
            const SizedBox(height: 8.0),
            PlatformSegmentedControl<int>(
              segments: [for (final n in kScoutGamesChoices) (n, '$n')],
              selected: settings.games,
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
              onChanged: (n) => _change(settings.copyWith(games: n)),
            ),
            const SizedBox(height: 6.0),
            Text('Their most recent ones. More games, steadier numbers.', style: hint),
            const SizedBox(height: 16.0),
            const Text('Time control', style: Styles.bold),
            const SizedBox(height: 8.0),
            PlatformSegmentedControl<ScoutSpeed>(
              segments: [for (final speed in ScoutSpeed.values) (speed, speed.label)],
              selected: settings.speed,
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
              onChanged: (speed) => _change(settings.copyWith(speed: speed)),
            ),
            const SizedBox(height: 6.0),
            Text("Pick the one you'll play them at.", style: hint),
            const SizedBox(height: 16.0),
            const Text('Accuracy from', style: Styles.bold),
            _SourceTile(
              key: const ValueKey('scout-source-lichess'),
              selected: !settings.phoneAnalysis,
              title: "Lichess's analysis only",
              subtitle: 'The games already analysed on lichess. Instant.',
              onTap: () => _change(settings.copyWith(phoneAnalysis: false)),
            ),
            _SourceTile(
              key: const ValueKey('scout-source-phone'),
              selected: settings.phoneAnalysis,
              title: 'Also analyse on this phone',
              subtitle:
                  'Up to ${settings.phoneGames} more · about $phoneMinutes min, while you read',
              onTap: () => _change(settings.copyWith(phoneAnalysis: true)),
              trailing: settings.phoneAnalysis
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Fewer',
                          icon: const Icon(Icons.remove),
                          onPressed: phoneIndex > 0
                              ? () => _change(
                                  settings.copyWith(
                                    phoneGames: kScoutPhoneGamesChoices[phoneIndex - 1],
                                  ),
                                )
                              : null,
                        ),
                        Text('${settings.phoneGames}', style: Styles.bold),
                        IconButton(
                          tooltip: 'More',
                          icon: const Icon(Icons.add),
                          onPressed: phoneIndex < kScoutPhoneGamesChoices.length - 1
                              ? () => _change(
                                  settings.copyWith(
                                    phoneGames: kScoutPhoneGamesChoices[phoneIndex + 1],
                                  ),
                                )
                              : null,
                        ),
                      ],
                    )
                  : null,
            ),
            const SizedBox(height: 12.0),
            FilledButton(
              onPressed: () async {
                final navigator = Navigator.of(context);
                await ref.read(scoutSettingsProvider.notifier).set(settings);
                navigator.pop(settings);
              },
              child: const Text('Scout'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A choice of where the accuracy comes from.
class const _SourceTile({
  super.key,
  required final bool selected,
  required final String title,
  required final String subtitle,
  required final VoidCallback onTap,
  final Widget? trailing,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: selected,
      leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

/// The scout of a player: the loading steps, then the report and its game plan. Nothing of it
/// shows while the user has a game on against them.
class const ScoutScreen({required final LightUser user, super.key}) extends ConsumerWidget {
  static Route<dynamic> buildRoute(LightUser user) {
    return buildScreenRoute(screen: ScoutScreen(user: user));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scout = ref.watch(scoutControllerProvider(user.id));
    final controller = ref.read(scoutControllerProvider(user.id).notifier);
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 13, color: scheme.onSurfaceVariant);
    final settings = scout.settings;

    Future<void> change() async {
      final changed = await showScoutSetupSheet(context, user);
      if (changed != null) await controller.restart(changed);
    }

    final speedLabel = settings.speed == ScoutSpeed.all
        ? 'all time controls'
        : settings.speed.label.toLowerCase();
    final setupLine = 'Last ${settings.games} games · $speedLabel';
    String record(ScoutScore s) =>
        '${s.games} ${s.games == 1 ? 'game' : 'games'} · ${s.wins} W · ${s.draws} D · ${s.losses} L';

    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text('Scout ${user.name}')),
      body: switch (scout.stage) {
        ScoutStage.playing => _Message(
          icon: Icons.lock_outline,
          title: "You're playing ${user.name}",
          detail:
              'Scouting opens again once the game is over. Looking them up during a game is '
              "outside help, which lichess doesn't allow.",
        ),
        ScoutStage.cantCheck => _Message(
          icon: Icons.cloud_off_outlined,
          title: "Can't check your current games",
          detail: 'Scouting needs to know you have no game on against them.',
          action: FilledButton(
            onPressed: () => controller.restart(settings),
            child: const Text('Retry'),
          ),
        ),
        ScoutStage.failed => _Message(
          icon: Icons.cloud_off_outlined,
          title: "Couldn't fetch their games",
          detail: 'Check your connection and try again.',
          action: FilledButton(
            onPressed: () => controller.restart(settings),
            child: const Text('Retry'),
          ),
        ),
        ScoutStage.checking || ScoutStage.fetching => ListView(
          padding: Styles.bodyPadding,
          children: [
            Text(setupLine, style: muted),
            const SizedBox(height: 8.0),
            _Step(
              done: scout.stage == ScoutStage.fetching,
              active: scout.stage == ScoutStage.checking,
              title: 'Your current games',
              subtitle: scout.stage == ScoutStage.fetching
                  ? 'No game on against ${user.name}'
                  : 'Checking',
            ),
            _Step(
              done: false,
              active: scout.stage == ScoutStage.fetching,
              title: 'Fetching their games',
              subtitle: '${scout.fetched} of ${settings.games}',
              progress: scout.stage == ScoutStage.fetching ? scout.fetched / settings.games : null,
            ),
            const _Step(
              done: false,
              active: false,
              title: 'Working out the report',
              subtitle: 'Openings, losses, the plan',
            ),
            if (settings.phoneAnalysis)
              _Step(
                done: false,
                active: false,
                title: 'Analysing on this phone',
                subtitle: 'Up to ${settings.phoneGames} games, after the report shows',
              ),
          ],
        ),
        ScoutStage.ready => switch (scout.report) {
          final report? when report.games > 0 => ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 12.0),
                child: Row(
                  children: [
                    Flexible(child: Text('$setupLine · ', style: muted)),
                    GestureDetector(
                      onTap: change,
                      child: Text(
                        'Change',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: StatStrip(
                  stats: [
                    (value: '${report.games}', label: 'Games'),
                    (value: '${report.overall.percent}%', label: 'Score'),
                    (value: '${report.asWhite.percent}%', label: 'As White'),
                    (value: '${report.asBlack.percent}%', label: 'As Black'),
                  ],
                ),
              ),
              ListSection(
                header: const Text('Game plan'),
                headerTrailing: report.enoughForPlan
                    ? Text('${report.plan.length} ${report.plan.length == 1 ? 'point' : 'points'}')
                    : null,
                children: [
                  if (!report.enoughForPlan)
                    const ListTile(title: Text('Not enough games for a plan yet.'))
                  else if (report.plan.isEmpty)
                    const ListTile(title: Text('Nothing stands out in these games.'))
                  else
                    for (final (index, point) in report.plan.indexed)
                      ListTile(
                        key: ValueKey('scout-plan-$index'),
                        leading: Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border.all(color: scheme.onSurface),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: Text('${index + 1}', style: Styles.bold),
                        ),
                        title: Text(point.title),
                        subtitle: Text(point.detail),
                      ),
                ],
              ),
              for (final side in Side.values)
                if (report.openingsWith(side) case final openings when openings.isNotEmpty)
                  ListSection(
                    header: Text('Openings as ${side == Side.white ? 'White' : 'Black'}'),
                    headerTrailing: const Text('most played'),
                    children: [
                      for (final opening in openings)
                        ListTile(
                          title: Text(opening.name),
                          subtitle: Text(record(opening.score)),
                          trailing: Text('${opening.score.percent}%', style: Styles.bold),
                        ),
                    ],
                  ),
              if (report.losses case final losses
                  when losses.resigned + losses.checkmated + losses.onTime + losses.other > 0)
                ListSection(
                  header: const Text('How they lose'),
                  headerTrailing: Text(
                    '${report.overall.losses} ${report.overall.losses == 1 ? 'loss' : 'losses'}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                      child: StatStrip(
                        stats: [
                          (value: '${losses.resigned}', label: 'Resigned'),
                          (value: '${losses.checkmated}', label: 'Checkmated'),
                          (value: '${losses.onTime}', label: 'On time'),
                          if (losses.other > 0) (value: '${losses.other}', label: 'Other'),
                        ],
                      ),
                    ),
                  ],
                ),
              ListSection(
                header: const Text('Accuracy'),
                headerTrailing: switch (report.accuracy) {
                  final a? when a.fromPhone > 0 => Text(
                    '${a.games} games · ${a.fromLichess} lichess, ${a.fromPhone} phone',
                  ),
                  final a? => Text('${a.games} analysed games'),
                  null => null,
                },
                children: [
                  if (scout.analysing)
                    ListTile(
                      leading: const Icon(Icons.memory),
                      title: const Text('Analysing on this phone'),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${scout.phoneDone} of ${scout.phoneTotal} games · about '
                            '${((scout.phoneTotal - scout.phoneDone) * _kPhoneSecondsPerGame / 60).ceil()} '
                            'min left',
                          ),
                          const SizedBox(height: 6.0),
                          LinearProgressIndicator(
                            value: scout.phoneTotal == 0
                                ? null
                                : scout.phoneDone / scout.phoneTotal,
                          ),
                        ],
                      ),
                      trailing: TextButton(
                        onPressed: controller.stopAnalysis,
                        child: const Text('Stop'),
                      ),
                    ),
                  if (report.accuracy case final accuracy?)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                      child: StatStrip(
                        stats: [
                          for (final phase in GamePhase.values)
                            if (accuracy.phases[phase] case final value?)
                              (value: '$value%', label: phase.label),
                          (
                            value: accuracy.blundersPerGame.toStringAsFixed(1),
                            label: 'Blunders/game',
                          ),
                        ],
                      ),
                    )
                  else if (!scout.analysing)
                    const ListTile(
                      title: Text('Fewer than $kScoutAccuracyMinGames analysed games.'),
                      subtitle: Text('Scout again with "Also analyse on this phone".'),
                    ),
                ],
              ),
              if (report.vsStronger.games > 0 || report.vsWeaker.games > 0)
                ListSection(
                  header: const Text('Rating gap'),
                  children: [
                    ListTile(
                      title: const Text('Against stronger players'),
                      subtitle: Text(
                        '${report.vsStronger.games} games, $kScoutRatingGap+ above them',
                      ),
                      trailing: Text('${report.vsStronger.percent}%', style: Styles.bold),
                    ),
                    ListTile(
                      title: const Text('Against weaker players'),
                      subtitle: Text(
                        '${report.vsWeaker.games} games, $kScoutRatingGap+ below them',
                      ),
                      trailing: Text('${report.vsWeaker.percent}%', style: Styles.bold),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 24.0, 16.0, 32.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Prep, not help.',
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontStyle: FontStyle.italic,
                        fontSize: 14.5,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      'Closed while you have a game on against ${user.name}.',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _ => _Message(
            icon: Icons.search_off,
            title: settings.speed == ScoutSpeed.all ? 'No games yet' : 'No $speedLabel games yet',
            detail: '${user.name} has no standard games against people to read here.',
            action: FilledButton(onPressed: change, child: const Text('Change')),
          ),
        },
      },
    );
  }
}

/// A message instead of the report: the lock, an error, no games.
class const _Message({
  required final IconData icon,
  required final String title,
  required final String detail,
  final Widget? action,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32),
            const SizedBox(height: 14.0),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
            ),
            const SizedBox(height: 8.0),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
            ),
            if (action case final action?) ...[const SizedBox(height: 18.0), action],
          ],
        ),
      ),
    );
  }
}

/// A loading step: ticked when done, highlighted while it runs.
class const _Step({
  required final bool done,
  required final bool active,
  required final String title,
  required final String subtitle,
  final double? progress,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: done || active ? 1.0 : 0.45,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          done
              ? Icons.check_circle
              : (active ? Icons.radio_button_checked : Icons.radio_button_unchecked),
        ),
        title: Text(title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(subtitle),
            if (progress case final progress?) ...[
              const SizedBox(height: 6.0),
              LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
            ],
          ],
        ),
      ),
    );
  }
}
