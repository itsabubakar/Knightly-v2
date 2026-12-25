import 'dart:async';

import 'package:dartchess/dartchess.dart' show kInitialFEN;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/auto_tag_run.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/review_widgets.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/stat_strip.dart';
import 'package:material_ui/material_ui.dart';

/// Asks which games to auto-tag, then starts tagging them and shows the run.
Future<void> showAutoTagRangeSheet(BuildContext context) async {
  final navigator = Navigator.of(context);
  final started = await showAdaptiveBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const AutoTagRangeSheet(),
  );
  if (started == true) navigator.push(AutoTagRunScreen.buildRoute());
}

/// "vs Lena_K · Rapid · lost".
String _gameLine(AutoTagCandidate game) => [
  'vs ${game.opponent}',
  game.perf.title,
  ?switch (game.result) {
    GameResult.win => 'won',
    GameResult.loss => 'lost',
    GameResult.draw => 'drew',
    null => null,
  },
].join(' · ');

/// "~5" minutes, at least 1.
String _minutes(Duration time) => '~${(time.inSeconds / 60).ceil().clamp(1, 9999)}';

/// The range of an Auto-tag games run: 7 days, 30 days, 3 months or dates, the time controls,
/// and whether the games already tagged too. The numbers follow the choice.
class const AutoTagRangeSheet({super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<AutoTagRangeSheet> createState() => _AutoTagRangeSheetState();
}

class _AutoTagRangeSheetState() extends ConsumerState<AutoTagRangeSheet> {
  /// 7, 30 or 90; null for dates of the user's choice.
  int? _days = 30;
  late DateTime _from = DateTime.now().subtract(const Duration(days: 30));
  DateTime _to = DateTime.now();
  ISet<Perf> _perfs = kAutoTagPerfs;
  bool _all = false;

  AutoTagRange get _range => switch (_days) {
    final days? => (since: lastDaysRange(days).since, until: null, perfs: kAutoTagPerfs, all: _all),
    null => (
      since: DateTime(_from.year, _from.month, _from.day),
      until: DateTime(_to.year, _to.month, _to.day).add(const Duration(days: 1)),
      perfs: _perfs,
      all: _all,
    ),
  };

  Future<void> _pickDate({required bool from}) async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: DateTime.now(),
      initialDate: from ? _from : _to,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (from) {
        _from = picked;
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = picked;
        if (_from.isAfter(_to)) _from = _to;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final games = ref.watch(autoTagCandidatesProvider(_range));
    final list = games.value;
    final toAnalyse = list?.where((game) => !game.analysed).length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: BottomSheetScrollableContainer(
        padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
        children: [
          Text(
            'Auto-tag your games',
            style: TextStyle(fontFamily: Mono.serif, fontSize: 26, color: scheme.onSurface),
          ),
          const SizedBox(height: 12.0),
          const ListSectionHeader(title: Text('Games from')),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final (days, label) in const [(7, '7 days'), (30, '30 days'), (90, '3 months')])
                MonoChip(
                  key: ValueKey('auto-tag-days-$days'),
                  label: label,
                  selected: _days == days,
                  onTap: () => setState(() => _days = days),
                ),
              MonoChip(
                key: const ValueKey('auto-tag-pick-dates'),
                label: 'Pick dates',
                selected: _days == null,
                onTap: () => setState(() => _days = null),
              ),
            ],
          ),
          if (_days == null) ...[
            const SizedBox(height: 12.0),
            Row(
              children: [
                _DateBox(
                  key: const ValueKey('auto-tag-from'),
                  label: 'From',
                  date: _from,
                  onTap: () => _pickDate(from: true),
                ),
                const SizedBox(width: 8.0),
                _DateBox(
                  key: const ValueKey('auto-tag-to'),
                  label: 'To',
                  date: _to,
                  onTap: () => _pickDate(from: false),
                ),
              ],
            ),
            const SizedBox(height: 16.0),
            const ListSectionHeader(title: Text('Time controls')),
            Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: [
                for (final perf in kAutoTagPerfs)
                  MonoChip(
                    label: perf.title,
                    selected: _perfs.contains(perf),
                    onTap: () => setState(
                      () => _perfs = _perfs.contains(perf) ? _perfs.remove(perf) : _perfs.add(perf),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16.0),
          const ListSectionHeader(title: Text('Which')),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              MonoChip(
                key: const ValueKey('auto-tag-not-tagged'),
                label: 'Not tagged yet',
                selected: !_all,
                onTap: () => setState(() => _all = false),
              ),
              MonoChip(
                key: const ValueKey('auto-tag-all'),
                label: 'All, add to my tags',
                selected: _all,
                onTap: () => setState(() => _all = true),
              ),
            ],
          ),
          const SizedBox(height: 16.0),
          StatStrip(
            stats: [
              (value: list == null ? '…' : '${list.length}', label: 'games'),
              (value: toAnalyse == null ? '…' : '$toAnalyse', label: 'to analyse'),
              (value: list == null ? '…' : _minutes(autoTagTime(list)), label: 'minutes'),
            ],
          ),
          const SizedBox(height: 10.0),
          Text(
            "Your tags stay as they are. Knightly tags only the flagged moves you haven't.",
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16.0),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 8.0),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('auto-tag-start'),
                  onPressed: list == null || list.isEmpty
                      ? null
                      : () {
                          ref.read(autoTagRunProvider.notifier).start(list);
                          Navigator.of(context).pop(true);
                        },
                  child: Text(
                    list == null
                        ? 'Tag'
                        : list.isEmpty
                        ? 'Nothing to tag'
                        : 'Tag ${list.length} ${list.length == 1 ? 'game' : 'games'}',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A date of the range, to pick.
class const _DateBox({
  required final String label,
  required final DateTime date,
  required final VoidCallback onTap,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12.0, 8.0, 12.0, 8.0),
          decoration: BoxDecoration(border: Border.all(color: scheme.outline)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
              Text(
                DateFormat.yMMMd().format(date),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tactic's name in the Found counts: "forks 3", "back rank 1".
const _tacticPlural = {
  'fork': 'forks',
  'pin': 'pins',
  'skewer': 'skewers',
  'mate': 'mates',
  'backRankMate': 'back rank',
  'freePiece': 'free pieces',
};

/// A tag of a game of the run: Knightly's in grey, the user's in cobalt with "yours".
class const _TagPill(final String label, {required final bool yours}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final color = yours ? scheme.primary : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 3.0),
      decoration: ShapeDecoration(
        shape: StadiumBorder(side: BorderSide(color: yours ? scheme.primary : scheme.outline)),
      ),
      child: Text(yours ? '$label · yours' : label, style: TextStyle(fontSize: 12.5, color: color)),
    );
  }
}

/// An Auto-tag games run: the game being tagged, the games tagged with their tags, the games up
/// next; then what was found. The run goes on when the screen is left.
class const AutoTagRunScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const AutoTagRunScreen());

  @override
  ConsumerState<AutoTagRunScreen> createState() => _AutoTagRunScreenState();
}

class _AutoTagRunScreenState() extends ConsumerState<AutoTagRunScreen> {
  /// Done: the list of the games under the summary ("Look at the games").
  bool _showGames = false;

  void _openGame(AutoTagRunGame game) => Navigator.of(context).pushHidingTabBar(
    AnalysisScreen.buildRoute(
      AnalysisOptions.archivedGame(
        orientation: game.game.side,
        gameId: game.game.id,
        initialMoveCursor: game.firstPly,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final run = ref.watch(autoTagRunProvider);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    String label(String id) => tagList.byId(id)?.label ?? id;
    final nameTactic = ref.watch(autoTagSettingsProvider.select((s) => s.nameTactic));
    final done = run?.status == AutoTagRunStatus.done;

    final tagged = [
      for (final game in run?.games ?? const IListConst<AutoTagRunGame>([]))
        if (game.done) game,
    ].reversed.toList();
    final upNext = [
      for (final (i, game) in (run?.games ?? const IListConst<AutoTagRunGame>([])).indexed)
        if (!game.done && !(run!.isRunning && i == run.current)) game,
    ];
    final taggedSection = [
      ListSectionHeader(title: const Text('Tagged'), trailing: Text('${tagged.length}')),
      for (final game in tagged)
        MonoRow(
          key: ValueKey('auto-tag-game-${game.game.id.value}'),
          title: _gameLine(game.game),
          subtitle: game.added.isEmpty && game.yours.isEmpty ? 'Nothing flagged' : null,
          trailing: game.firstPly != null
              ? Icon(Icons.chevron_right, size: 18, color: scheme.outline)
              : null,
          onTap: game.firstPly != null ? () => _openGame(game) : null,
          below: game.added.isEmpty && game.yours.isEmpty
              ? null
              : Wrap(
                  spacing: 6.0,
                  runSpacing: 6.0,
                  children: [
                    for (final id in game.yours) _TagPill(label(id), yours: true),
                    for (final (i, id) in game.added.indexed)
                      _TagPill(
                        autoTagLabel(label(id), game.themeAt(i), nameTactic: nameTactic),
                        yours: false,
                      ),
                  ],
                ),
        ),
    ];

    return PlatformScaffold(
      appBar: PlatformAppBar(
        leading: done
            ? IconButton(
                key: const ValueKey('auto-tag-close'),
                icon: const Icon(Icons.close),
                onPressed: () {
                  ref.read(autoTagRunProvider.notifier).dismiss();
                  Navigator.of(context).pop();
                },
              )
            : null,
        title: const Text('Tagging your games'),
      ),
      body: switch (run) {
        null => Center(child: Text('No games being tagged.', style: muted)),
        final run when done => ListView(
          padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 32.0),
          children: [
            ReviewTitle('${run.total} ${run.total == 1 ? 'game' : 'games'} tagged.'),
            StatStrip(
              stats: [
                (value: '${run.total}', label: 'games'),
                (value: '${run.tagsAdded}', label: 'tags added'),
                (value: '${run.yoursKept}', label: 'of yours kept'),
              ],
            ),
            const SizedBox(height: 20.0),
            if (run.found.isNotEmpty) ...[
              const ListSectionHeader(title: Text('Found')),
              for (final MapEntry(key: id, value: count) in run.found.take(4))
                MonoRow(
                  key: ValueKey('auto-tag-found-$id'),
                  title: label(id),
                  // The tactics a missed tactic was: "forks 3, pins 2".
                  subtitle: switch (run.tacticsOf(id)) {
                    final tactics when tactics.isEmpty => null,
                    final tactics => [
                      for (final MapEntry(key: theme, value: n) in tactics)
                        '${_tacticPlural[theme] ?? theme} $n',
                    ].join(', '),
                  },
                  trailing: Text(
                    '$count',
                    style: const TextStyle(fontFamily: Mono.serif, fontSize: 20),
                  ),
                ),
            ],
            if (run.found.length > 4 || run.nothingFound > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Text(
                  [
                    if (run.found.length > 4) 'and ${run.found.length - 4} more',
                    if (run.nothingFound > 0)
                      '${run.nothingFound} ${run.nothingFound == 1 ? 'game had' : 'games had'} nothing flagged',
                  ].join(' · '),
                  style: muted,
                ),
              ),
            const SizedBox(height: 16.0),
            BlockButton(
              key: const ValueKey('auto-tag-see-insights'),
              label: 'See your insights',
              onPressed: () {
                ref.read(autoTagRunProvider.notifier).dismiss();
                Navigator.of(context).pushReplacement(InsightsScreen.buildRoute());
              },
            ),
            const SizedBox(height: 8.0),
            BlockButton(
              key: const ValueKey('auto-tag-look-at-games'),
              label: _showGames ? 'Hide the games' : 'Look at the games',
              kind: BlockButtonKind.outlined,
              onPressed: () => setState(() => _showGames = !_showGames),
            ),
            if (_showGames) ...[const SizedBox(height: 20.0), ...taggedSection],
          ],
        ),
        final run => Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 16.0),
                children: [
                  Text(
                    '${run.done} of ${run.total}.',
                    key: const ValueKey('auto-tag-progress'),
                    style: TextStyle(
                      fontFamily: Mono.serif,
                      fontSize: 34,
                      height: 1.05,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8.0),
                  LinearProgressIndicator(
                    value: run.total == 0 ? null : run.done / run.total,
                    minHeight: 2.0,
                    backgroundColor: scheme.outlineVariant,
                  ),
                  const SizedBox(height: 8.0),
                  Text(
                    run.isRunning
                        ? 'About ${_minutes(run.timeLeft).substring(1)} '
                              '${run.timeLeft.inSeconds <= 60 ? 'minute' : 'minutes'} left · '
                              'carries on if you leave'
                        : 'Stopped. The games done stay done.',
                    style: muted,
                  ),
                  if (run.now case final now?) ...[
                    const SizedBox(height: 20.0),
                    const ListSectionHeader(title: Text('Now')),
                    MonoRow(
                      key: const ValueKey('auto-tag-now'),
                      leading: BoardThumbnail(
                        size: 44.0,
                        orientation: now.game.side,
                        fen: now.game.lastFen ?? kInitialFEN,
                      ),
                      title: _gameLine(now.game),
                      emphasis: switch (run.analysing) {
                        (:final evaluated, :final moves) => 'Analysing · move $evaluated of $moves',
                        null => now.game.analysed ? 'Tagging' : 'Analysing',
                      },
                      below: LinearProgressIndicator(
                        value: switch (run.analysing) {
                          (:final evaluated, :final moves) when moves > 0 => evaluated / moves,
                          _ => null,
                        },
                        minHeight: 2.0,
                        backgroundColor: scheme.outlineVariant,
                      ),
                    ),
                  ],
                  if (tagged.isNotEmpty) ...[const SizedBox(height: 20.0), ...taggedSection],
                  if (upNext.isNotEmpty) ...[
                    const SizedBox(height: 20.0),
                    ListSectionHeader(
                      title: Text(run.isRunning ? 'Up next' : 'Left'),
                      trailing: Text('${upNext.length}'),
                    ),
                    for (final game in upNext)
                      MonoRow(
                        title: _gameLine(game.game),
                        subtitle: game.game.analysed ? 'Analysed · tags at once' : 'To analyse',
                        muted: true,
                      ),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 12.0),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('auto-tag-stop'),
                        onPressed: run.isRunning
                            ? ref.read(autoTagRunProvider.notifier).stop
                            : () {
                                ref.read(autoTagRunProvider.notifier).dismiss();
                                Navigator.of(context).pop();
                              },
                        child: Text(run.isRunning ? 'Stop' : 'Close'),
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        key: const ValueKey('auto-tag-keep-going'),
                        onPressed: run.isRunning
                            ? () => Navigator.of(context).pop()
                            : ref.read(autoTagRunProvider.notifier).resume,
                        child: Text(run.isRunning ? 'Keep going in the background' : 'Resume'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      },
    );
  }
}

/// While games are auto-tagged, a small bar floating above the tab bar, on every tab: how far it
/// is, what it's doing, a thin progress line. Tapping it opens the run. When it's done, it says
/// what it found for a few seconds.
class const AutoTagFloatingBar({super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<AutoTagFloatingBar> createState() => _AutoTagFloatingBarState();
}

class _AutoTagFloatingBarState() extends ConsumerState<AutoTagFloatingBar> {
  /// The done bar went away after a few seconds.
  bool _doneShown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    ref.listenManual(autoTagRunProvider.select((run) => run?.status), (previous, next) {
      _timer?.cancel();
      if (next == AutoTagRunStatus.done) {
        _timer = Timer(const Duration(seconds: 8), () {
          if (mounted) setState(() => _doneShown = true);
        });
      } else if (_doneShown) {
        setState(() => _doneShown = false);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _open() =>
      ref.read(currentNavigatorKeyProvider).currentState?.push(AutoTagRunScreen.buildRoute());

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(autoTagRunProvider);
    if (run == null || (run.status == AutoTagRunStatus.done && _doneShown)) {
      return const SizedBox.shrink();
    }
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final tagsSoFar = run.games.isEmpty ? 0 : run.tagsAdded;
    final (
      String title,
      String line,
      Widget icon,
      String? action,
      VoidCallback? onAction,
    ) = switch (run.status) {
      AutoTagRunStatus.running => (
        'Tagging · ${run.done + 1} of ${run.total}',
        switch ((run.now, run.analysing)) {
          (final now?, (:final evaluated, :final moves)) =>
            'Analysing vs ${now.game.opponent} · move $evaluated of $moves',
          (final now?, null) => 'vs ${now.game.opponent} · $tagsSoFar tags so far',
          _ => '$tagsSoFar tags so far',
        },
        const SizedBox.square(dimension: 14.0, child: CircularProgressIndicator(strokeWidth: 1.5)),
        null,
        null,
      ),
      AutoTagRunStatus.done => (
        '${run.total} ${run.total == 1 ? 'game' : 'games'} tagged',
        '${run.tagsAdded} tags added · your ${run.yoursKept} kept',
        Icon(Icons.check, size: 16.0, color: scheme.primary),
        'See',
        _open,
      ),
      AutoTagRunStatus.stopped => (
        'Tagging stopped',
        '${run.done} of ${run.total} done',
        Icon(Icons.pause, size: 16.0, color: scheme.onSurfaceVariant),
        'Resume',
        ref.read(autoTagRunProvider.notifier).resume,
      ),
    };
    return Material(
      key: const ValueKey('auto-tag-floating-bar'),
      color: scheme.surfaceContainerHigh,
      elevation: 3.0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14.0),
        side: BorderSide(color: scheme.outlineVariant, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _open,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14.0, 8.0, 6.0, 8.0),
              child: Row(
                children: [
                  icon,
                  const SizedBox(width: 12.0),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(line, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  if (action != null)
                    TextButton(onPressed: onAction, child: Text(action))
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: Icon(Icons.chevron_right, size: 20, color: scheme.outline),
                    ),
                ],
              ),
            ),
            if (run.status == AutoTagRunStatus.running)
              LinearProgressIndicator(
                value: run.total == 0 ? null : run.done / run.total,
                minHeight: 2.0,
                backgroundColor: Colors.transparent,
              ),
          ],
        ),
      ),
    );
  }
}
