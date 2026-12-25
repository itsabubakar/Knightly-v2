import 'dart:math' as math;

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/auto_tag_run.dart';
import 'package:lichess_mobile/src/model/review/auto_tagging.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/l10n.dart';
import 'package:lichess_mobile/src/utils/l10n_context.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/auto_tag_run_screen.dart';
import 'package:lichess_mobile/src/view/review/pattern_screen.dart';
import 'package:lichess_mobile/src/view/review/tag_list_screen.dart';
import 'package:lichess_mobile/src/view/review/tag_queue.dart';
import 'package:lichess_mobile/src/view/review/tagging_settings_screen.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

/// Game insights: the user's games, tags and notes together, to recognise their patterns and work
/// on them. Three tabs: Overview, Patterns (each tag as a file of its cases) and Games (each
/// reviewed game as a timeline of its tagged moves).
class const InsightsScreen({
  /// The tab it opens on: 0 Overview, 1 Patterns, 2 Games.
  final int initialTab = 0,

  /// The filter of the Games tab it opens with.
  final GamesFilter gamesFilter = const AllGames(),
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({
    int initialTab = 0,
    GamesFilter gamesFilter = const AllGames(),
  }) => buildScreenRoute(
    screen: InsightsScreen(initialTab: initialTab, gamesFilter: gamesFilter),
  );

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState()
    extends ConsumerState<InsightsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 3,
    initialIndex: widget.initialTab,
    vsync: this,
  );
  InsightsPeriod _period = InsightsPeriod.month;
  DateTimeRange? _customRange;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _pickCustomRange() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2010),
      lastDate: DateTime.now(),
      initialDateRange: _customRange,
    );
    if (range != null && mounted) {
      setState(() {
        _period = InsightsPeriod.custom;
        _customRange = range;
      });
    }
  }

  InsightsRange get _range => switch (_period) {
    InsightsPeriod.custom when _customRange != null => (
      from: _customRange!.start,
      to: _customRange!.end.add(const Duration(days: 1)),
    ),
    InsightsPeriod.custom => lastDays(30, DateTime.now()),
    _ => lastDays(_period.days!, DateTime.now()),
  };

  @override
  Widget build(BuildContext context) {
    final range = _range;
    final data = ref.watch(insightsProvider(range));
    final untagged = ref.watch(untaggedGamesProvider).value?.length ?? 0;
    final running = ref.watch(autoTagRunProvider.select((run) => run?.isRunning ?? false));
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: const Text('Game insights'),
        actions: [
          IconButton(
            tooltip: 'Tags',
            icon: const Icon(Icons.sell_outlined),
            onPressed: () => Navigator.of(context).push(TagListScreen.buildRoute()),
          ),
          IconButton(
            key: const ValueKey('insights-settings'),
            tooltip: 'Tagging and insights',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(TaggingSettingsScreen.buildRoute()),
          ),
        ],
        bottom: PlatformTabBar(controller: _tabs, tabs: const ['Overview', 'Patterns', 'Games']),
      ),
      body: Column(
        children: [
          // Games not tagged: Auto-tag them, a one-off run (whoever tags new games).
          if (untagged > 0 && !running)
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 0.0),
              child: Container(
                key: const ValueKey('insights-untagged'),
                padding: const EdgeInsets.fromLTRB(14.0, 10.0, 10.0, 10.0),
                decoration: BoxDecoration(
                  border: Border.all(color: ColorScheme.of(context).outlineVariant),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.sell_outlined, size: 18.0),
                    const SizedBox(width: 12.0),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$untagged ${untagged == 1 ? 'game' : 'games'} not tagged',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            'Last 30 days',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ColorScheme.of(context).onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton(
                      key: const ValueKey('insights-auto-tag'),
                      onPressed: () => showAutoTagRangeSheet(context),
                      child: const Text('Auto-tag'),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 4.0),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8.0,
                runSpacing: 8.0,
                children: [
                  for (final period in InsightsPeriod.values)
                    ChoiceChip(
                      label: Text(
                        period == InsightsPeriod.custom && _customRange != null
                            ? '${DateFormat.MMMd().format(_customRange!.start)} – '
                                  '${DateFormat.MMMd().format(_customRange!.end)}'
                            : period.label,
                      ),
                      selected: _period == period,
                      onSelected: (_) => period == InsightsPeriod.custom
                          ? _pickCustomRange()
                          : setState(() => _period = period),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: switch (data) {
              AsyncData(:final value?) => TabBarView(
                controller: _tabs,
                children: [
                  _Overview(data: value, range: range),
                  _Patterns(data: value, range: range),
                  _Games(data: value, initialFilter: widget.gamesFilter),
                ],
              ),
              AsyncData() => const Center(child: Text('Sign in to see your insights.')),
              AsyncError() => const Center(child: Text('Could not load your insights.')),
              _ => const Center(child: CircularProgressIndicator.adaptive()),
            },
          ),
        ],
      ),
    );
  }
}

/// "up from 5", "down from 9", "as many as".
String _change(int now, int before) => now > before
    ? 'up from $before'
    : now < before
    ? 'down from $before'
    : 'as many as';

class const _Overview({required final InsightsData data, required final InsightsRange range})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final toTag = ref.watch(movesToTagProvider).value?.length ?? 0;
    // The focus chosen in the weekly review, in cobalt.
    final focus = ref.watch(currentFocusProvider).value?.focusTag;
    final top = data.headline;
    final auto = ref.watch(autoTagSettingsProvider.select((s) => s.mode)) == TagMode.automatically;
    // The games only Knightly tagged (auto tagging), and those the user tagged.
    final autoNotes = ref.watch(autoTagNotesProvider).value;
    final byKnightly = data.games
        .where(
          (game) =>
              game.tags.isNotEmpty &&
              game.tags.every(
                (tag) =>
                    autoNotes?[autoNoteKey(game.info.gameId.value, tag.ply, tag.tagId)] != null,
              ),
        )
        .length;
    final maxPhase = data.phases.values.fold(0, math.max);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 32.0),
      children: [
        if (top == null) ...[
          Text(
            'No mistakes tagged in this period.',
            style: TextStyle(fontFamily: Mono.serif, fontSize: 28, color: scheme.onSurface),
          ),
          const SizedBox(height: 8.0),
          Text(
            auto
                ? 'Knightly tags your games as they’re analysed: their mistakes come together here.'
                : 'Open one of your finished games, tap Tag on the moves that went wrong, and they '
                      'come together here.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ] else ...[
          Text(
            patternHeadline(tagList.byId(top.tagId)?.label ?? top.tagId, top),
            style: TextStyle(
              fontFamily: Mono.serif,
              fontSize: 28,
              height: 1.1,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 8.0),
          Text(
            [
              'In ${top.games} of ${data.gamesCounted} games, ${_change(top.moves, top.previousMoves)} the period before.',
              if (top.mainPhase case final phase?) 'Mostly in the ${phase.label.toLowerCase()}.',
            ].join(' '),
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 8.0),
        Text(
          byKnightly == 0
              ? 'From ${data.gamesPlayed} games played: ${data.games.length} reviewed by you.'
              : 'From ${data.gamesPlayed} games played: $byKnightly tagged by Knightly, '
                    '${data.games.length - byKnightly} by you.',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0),
        ),
        if (toTag > 0) ...[
          const SizedBox(height: 12.0),
          Card(
            child: ListTile(
              key: const ValueKey('moves-to-tag'),
              leading: Icon(Icons.circle, size: 10.0, color: scheme.primary),
              title: Text('$toTag ${toTag == 1 ? 'move' : 'moves'} to tag'),
              subtitle: const Text('The analysis flagged them in your games. What went wrong?'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openMovesToTag(context, ref),
            ),
          ),
        ],
        if (data.mistakes.isNotEmpty) ...[
          const SizedBox(height: 20.0),
          const Text('Your patterns', style: Styles.sectionTitle),
          for (final stat in data.mistakes)
            PatternRow(
              stat: stat,
              label: tagList.byId(stat.tagId)?.label ?? stat.tagId,
              gamesCounted: data.gamesCounted,
              isFocus: stat.tagId == focus,
              onTap: () =>
                  Navigator.of(context).push(PatternScreen.buildRoute(stat.tagId, range: range)),
            ),
          const SizedBox(height: 20.0),
          const Text('Where they happen', style: Styles.sectionTitle),
          const SizedBox(height: 8.0),
          for (final phase in GamePhase.values)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Row(
                children: [
                  SizedBox(width: 96.0, child: Text(phase.label)),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: maxPhase == 0 ? 0 : (data.phases[phase] ?? 0) / maxPhase,
                      minHeight: 6.0,
                      color: scheme.onSurface,
                      backgroundColor: scheme.outlineVariant,
                    ),
                  ),
                  SizedBox(
                    width: 32.0,
                    child: Text('${data.phases[phase] ?? 0}', textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
        ],
        if (data.facts.isNotEmpty) ...[
          const SizedBox(height: 20.0),
          const Text('What they cost', style: Styles.sectionTitle),
          for (final (i, fact) in data.facts.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(
                '${i + 1}',
                style: const TextStyle(fontFamily: Mono.serif, fontSize: 18),
              ),
              title: Text(fact.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(fact.detail),
            ),
        ],
      ],
    );
  }
}

/// A pattern in a list: its tag, its 8-week line and its count with the change.
class const PatternRow({
  required final PatternStat stat,
  required final String label,
  required final VoidCallback onTap,

  /// The games of the period, for "in 6 of 14 games"; not shown when null.
  final int? gamesCounted,

  /// Whether it's the user's focus (from their weekly review).
  final bool isFocus = false,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final delta = stat.moves - stat.previousMoves;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10.0),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: isFocus
                        ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w700)
                        : null,
                  ),
                  if (gamesCounted case final total?)
                    Text(
                      inGamesOf(stat.games, total),
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.5),
                    ),
                  if (isFocus)
                    Text('Your focus', style: TextStyle(color: scheme.primary, fontSize: 11.0)),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: SizedBox(
                height: 20.0,
                child: Sparkline(values: stat.weekly, color: isFocus ? scheme.primary : null),
              ),
            ),
            SizedBox(
              width: 64.0,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${stat.moves} ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: delta > 0
                          ? '▲$delta'
                          : delta < 0
                          ? '▼${-delta}'
                          : '–',
                      // Fewer mistakes is better: cobalt.
                      style: TextStyle(
                        fontSize: 12.0,
                        color: delta < 0 ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small line of [values], oldest first.
class const Sparkline({
  required final IList<int> values,
  final Color? color,

  /// A dot on the last value, and a hairline at the bottom (the weekly review's line).
  final Color? lastDot,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return CustomPaint(
      painter: _SparklinePainter(
        values,
        color ?? scheme.onSurface,
        lastDot: lastDot,
        baseline: lastDot == null ? null : scheme.outlineVariant,
      ),
      size: Size.infinite,
    );
  }
}

class _SparklinePainter(
  final IList<int> values,
  final Color color, {
  final Color? lastDot,
  final Color? baseline,
}) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final top = math.max(1, values.fold(0, math.max));
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (final (i, value) in values.indexed) {
      final x = size.width * i / (values.length - 1);
      final y = size.height - 2 - (size.height - 4) * value / top;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    if (baseline != null) {
      canvas.drawLine(
        Offset(0, size.height - 0.5),
        Offset(size.width, size.height - 0.5),
        Paint()..color = baseline!,
      );
    }
    canvas.drawPath(path, paint);
    if (lastDot != null) {
      final y = size.height - 2 - (size.height - 4) * values.last / top;
      canvas.drawCircle(Offset(size.width - 3, y), 3.0, Paint()..color = lastDot!);
    }
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.values != values ||
      old.color != color ||
      old.lastDot != lastDot ||
      old.baseline != baseline;
}

class const _Patterns({required final InsightsData data, required final InsightsRange range})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    final notes = ref.watch(patternNotesProvider).value ?? const IMapConst<String, String>({});
    Widget file(PatternStat stat) {
      final description = notes[stat.tagId];
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          tagList.byId(stat.tagId)?.label ?? stat.tagId,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                '${stat.moves} ${stat.moves == 1 ? 'case' : 'cases'} ${inGamesOf(stat.games, data.gamesCounted)}',
                '${stat.notes} with notes',
                if (stat.last case final last?) 'last ${relativeDate(context.l10n, last)}',
              ].join(' · '),
            ),
            if (description != null)
              Padding(
                padding: const EdgeInsets.only(top: 6.0),
                child: Text(
                  '"$description"',
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 15, color: scheme.onSurface),
                ),
              )
            else if (stat.moves >= 3)
              const Padding(
                padding: EdgeInsets.only(top: 6.0),
                child: Text("No description yet: write one once you've looked at the cases."),
              ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(PatternScreen.buildRoute(stat.tagId, range: range)),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 32.0),
      children: [
        if (data.mistakes.isEmpty && data.good.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24.0),
            child: Text(
              'Each tag becomes a pattern: its cases, your notes, and your own description of it. '
              'Tag moves in your games to start.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final stat in data.mistakes) file(stat),
        if (data.good.isNotEmpty) ...[
          const SizedBox(height: 16.0),
          const Text('What went right', style: Styles.sectionTitle),
          for (final stat in data.good) file(stat),
        ],
      ],
    );
  }
}

class const _Games({required final InsightsData data, required final GamesFilter initialFilter})
    extends ConsumerStatefulWidget {
  @override
  ConsumerState<_Games> createState() => _GamesState();
}

/// The reviewed games, filtered (all, with moves to tag, by game tag): every
/// reviewed game is here, there is no other list of them.
class _GamesState() extends ConsumerState<_Games> {
  late GamesFilter _filter = widget.initialFilter;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final scheme = ColorScheme.of(context);
    ref.watch(tagListProvider);
    final tagList = ref.read(tagListProvider.notifier);
    ref.watch(verdictTagListProvider);
    final verdictList = ref.read(verdictTagListProvider.notifier);
    // The flagged moves left to tag, by game.
    final toTag = <String, int>{};
    for (final card in ref.watch(movesToTagProvider).value ?? const IListConst<TrainingCard>([])) {
      if (mistakeCardMove(card) case final move?) {
        toTag[move.gameId] = (toTag[move.gameId] ?? 0) + 1;
      }
    }
    int toTagOf(ReviewedGame game) => toTag[game.info.gameId.value] ?? 0;
    final all = [...data.games]..sort((a, b) => b.info.playedAt.compareTo(a.info.playedAt));
    int count(GamesFilter filter) =>
        all.where((g) => gamePasses(filter, g, toTag: toTagOf(g))).length;
    final verdictsInUse = {for (final g in all) ...g.verdicts}.toList()..sort();
    final filters = <(GamesFilter, String)>[
      (const AllGames(), 'All'),
      (const GamesToTag(), 'To tag'),
      for (final id in verdictsInUse) (GamesWithVerdict(id), verdictList.byId(id)?.label ?? id),
    ];
    final games = all.where((g) => gamePasses(_filter, g, toTag: toTagOf(g))).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 32.0),
      children: [
        Wrap(
          spacing: 8.0,
          runSpacing: 8.0,
          children: [
            for (final (filter, label) in filters)
              if (filter == _filter || filter is AllGames || count(filter) > 0)
                ChoiceChip(
                  key: ValueKey('games-filter-$label'),
                  label: Text('$label · ${count(filter)}'),
                  selected: filter == _filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
          ],
        ),
        const SizedBox(height: 8.0),
        if (games.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: Text(
              all.isEmpty ? 'No reviewed games in this period.' : 'No games with this filter.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        for (final (index, game) in games.indexed) ...[
          if (index > 0) const Divider(height: 24.0),
          _GameEntry(
            game: game,
            result: data.results[game.info.gameId.value],
            toTag: toTagOf(game),
            tagLabel: (id) => tagList.byId(id)?.label ?? id,
            isGood: (id) => tagList.byId(id)?.kind == TagKind.good,
            verdictLabel: (id) => verdictList.byId(id)?.label ?? id,
          ),
        ],
      ],
    );
  }
}

/// A reviewed game: its game tags, the timeline of its tagged moves and what's left to do.
/// It opens at its first tagged move; a dot opens that move.
class const _GameEntry({
  required final ReviewedGame game,
  required final GameResult? result,
  required final int toTag,
  required final String Function(String id) tagLabel,
  required final bool Function(String id) isGood,
  required final String Function(String id) verdictLabel,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final info = game.info;
    void open(int? ply) => Navigator.of(context).pushHidingTabBar(
      AnalysisScreen.buildRoute(
        AnalysisOptions.archivedGame(
          orientation: info.orientation,
          gameId: info.gameId,
          initialMoveCursor: ply,
        ),
      ),
    );
    final plies = {for (final tag in game.tags) tag.ply}.toList()..sort();
    String tagsAt(int ply) =>
        game.tags.where((t) => t.ply == ply).map((t) => tagLabel(t.tagId)).join(', ');
    final missing = [if (game.verdicts.isEmpty) 'No game tags yet'];
    return InkWell(
      key: ValueKey('reviewed-game-${info.gameId.value}'),
      onTap: () => open(plies.firstOrNull),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    'vs ${info.opponent}',
                    switch (result) {
                      GameResult.win => 'Won',
                      GameResult.loss => 'Lost',
                      GameResult.draw => 'Drawn',
                      null => null,
                    },
                  ].nonNulls.join(' · '),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
              Text(
                relativeDate(context.l10n, info.playedAt),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0),
              ),
            ],
          ),
          if (game.verdicts.isNotEmpty)
            Text(
              game.verdicts.map(verdictLabel).join(' · '),
              style: TextStyle(color: scheme.primary, fontSize: 12.5),
            ),
          if (plies.isNotEmpty) ...[
            const SizedBox(height: 8.0),
            GameTimeline(
              plies: info.plies ?? plies.last,
              marks: [
                for (final ply in plies)
                  (
                    ply: ply,
                    good: game.tags.where((t) => t.ply == ply).every((t) => isGood(t.tagId)),
                  ),
              ],
              onTap: open,
            ),
            const SizedBox(height: 4.0),
            Text(
              [for (final ply in plies) '${tagsAt(ply)} (${(ply + 1) ~/ 2})'].join(' · '),
              style: const TextStyle(fontSize: 13),
            ),
          ],
          if (toTag > 0)
            InkWell(
              onTap: () => openMovesToTag(context, ref, gameId: info.gameId.value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.0),
                child: Text(
                  '$toTag to tag',
                  style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          if (missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                missing.join(' · '),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.0),
              ),
            ),
        ],
      ),
    );
  }
}

/// A game from its first move to its last ([plies]), with a dot on each of the [marks]: ink for a
/// mistake, outlined for a good move. Tapping a dot opens that move.
class const GameTimeline({
  required final int plies,
  required final List<({int ply, bool good})> marks,
  required final void Function(int ply) onTap,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        double x(int ply) => plies <= 1 ? 0 : (width - 10) * (ply - 1) / (plies - 1);
        return SizedBox(
          height: 22.0,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 10,
                child: Container(height: 2, color: scheme.outlineVariant),
              ),
              for (final mark in marks)
                Positioned(
                  left: x(mark.ply).clamp(0, width - 10),
                  top: 5,
                  child: GestureDetector(
                    onTap: () => onTap(mark.ply),
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: mark.good ? scheme.surface : scheme.onSurface,
                        border: Border.all(color: scheme.onSurface, width: 1.5),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
