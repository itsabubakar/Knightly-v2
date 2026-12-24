import 'dart:async';
import 'dart:math' as math;

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/lichess_icons.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/view/training/puzzle_detail_screen.dart';
import 'package:lichess_mobile/src/view/training/training_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_choice_chip.dart';
import 'package:material_ui/material_ui.dart';

/// "42 · 6 due · 15 learnt".
String _countsLine(PuzzleCounts counts) => [
  '${counts.total}',
  if (counts.due > 0) '${counts.due} due',
  if (counts.learnt > 0) '${counts.learnt} learnt',
].join(' · ');

/// Add a puzzle: from pictures (screenshots, a photo, a FEN pasted: read and checked on the
/// picture screens), a book, a position picked in analysis (⋯ › Make a puzzle), or one set up in
/// the board editor.
///
/// The screens open on [navigator] (the current one when null), after [then], e.g. closing the
/// sheet the section is in.
class const AddPuzzleSection({final NavigatorState? navigator, final VoidCallback? then, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final navigator = this.navigator ?? Navigator.of(context);
    void open(Future<void> Function() action) {
      then?.call();
      unawaited(action());
    }

    Future<void> setUp() async {
      final checked = await navigator.push(
        BoardEditorScreen.buildPickRoute((
          initialVariant: Variant.standard,
          initialFen: null,
          initialOrientation: null,
        )),
      );
      if (checked != null) await navigator.push(NewPuzzleScreen.buildRoute(fen: checked));
    }

    return ListSection(
      header: const Text('Add a puzzle'),
      hasLeading: true,
      children: [
        ListTile(
          key: const ValueKey('add-puzzle-screenshot'),
          leading: const Icon(Icons.upload_outlined),
          title: const Text('From a screenshot'),
          subtitle: const Text('Chess Tempo, Reddit… or share one to Knightly'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(() => showFromPictureSheet(navigator.context)),
        ),
        ListTile(
          key: const ValueKey('add-puzzle-book'),
          leading: const Icon(Icons.menu_book_outlined),
          title: const Text('From a book or PDF'),
          subtitle: const Text('Open it, tap a diagram'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(() => navigator.push(BooksScreen.buildRoute())),
        ),
        ListTile(
          key: const ValueKey('add-puzzle-position'),
          leading: const Icon(Icons.search),
          title: const Text('From a position'),
          subtitle: const Text('Pick any position in analysis: ⋯ › Make a puzzle'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(
            () => navigator.pushHidingTabBar(
              AnalysisScreen.buildRoute(
                const AnalysisOptions.standalone(variant: Variant.standard),
              ),
            ),
          ),
        ),
        ListTile(
          key: const ValueKey('add-puzzle-set-up'),
          leading: const Icon(Icons.edit_outlined),
          title: const Text('Set up a position'),
          subtitle: const Text('Place the pieces in the board editor'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(setUp),
        ),
      ],
    );
  }
}

/// Adds a puzzle: the [AddPuzzleSection] in a sheet.
Future<void> addPuzzle(BuildContext context, WidgetRef ref) {
  final navigator = Navigator.of(context);
  return showAdaptiveBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AddPuzzleSection(navigator: navigator, then: () => Navigator.of(sheetContext).pop()),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// The kinds a review can be made of, as the "Which and how many" sheet shows them.
const _reviewKinds = [
  ('From your games', [TrainingKind.mistake]),
  ('Imported', [TrainingKind.imported, TrainingKind.book]),
];

/// [groups] in one list: the groups in turn when [mixed] (so the next kind isn't predictable), else
/// one group after the other.
List<TrainingCard> _reviewOrder(List<List<TrainingCard>> groups, {required bool mixed}) {
  if (!mixed) return [for (final group in groups) ...group];
  final longest = groups.fold(0, (n, group) => math.max(n, group.length));
  return [
    for (var i = 0; i < longest; i++)
      for (final group in groups)
        if (i < group.length) group[i],
  ];
}

/// Asks which kinds of the puzzles [due] to review, how many and whether mixed: the ids of the cards
/// to review, in order; null when dismissed. What's left stays due.
Future<IList<String>?> chooseReview(BuildContext context, IList<TrainingCard> due) {
  final groups = [
    for (final (label, kinds) in _reviewKinds)
      if (due.where((card) => kinds.contains(card.kind)).toList() case final cards
          when cards.isNotEmpty)
        (label: label, cards: cards),
  ];
  final chosen = {for (final group in groups) group.label};
  // 0: all of them.
  var howMany = 0;
  var mixed = true;
  return showAdaptiveBottomSheet<IList<String>>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final scheme = ColorScheme.of(context);
        final picked = [
          for (final group in groups)
            if (chosen.contains(group.label)) group.cards,
        ];
        final available = picked.fold(0, (n, cards) => n + cards.length);
        final count = howMany == 0 ? available : math.min(howMany, available);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The title over an ink rule, with a close button.
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: scheme.onSurface)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        'Review',
                        style: TextStyle(
                          fontFamily: Mono.serif,
                          fontSize: 22,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${due.length} due',
                          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                        ),
                      ),
                      SemanticIconButton(
                        key: const ValueKey('review-close'),
                        icon: const Icon(Icons.close),
                        semanticsLabel: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const ListSectionHeader(title: Text('Kinds')),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final group in groups)
                      FilterChip(
                        key: ValueKey('review-kind-${group.label}'),
                        showCheckmark: false,
                        label: Text('${group.label} · ${group.cards.length}'),
                        selected: chosen.contains(group.label),
                        onSelected: (on) => setState(
                          () => on ? chosen.add(group.label) : chosen.remove(group.label),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const ListSectionHeader(title: Text('How many')),
                const SizedBox(height: 6),
                Wrap(
                  key: const ValueKey('review-how-many'),
                  spacing: 8,
                  children: [
                    for (final (n, label) in [(5, '5'), (10, '10'), (0, 'All $available')])
                      PlatformChoiceChip(
                        key: ValueKey('review-how-many-$n'),
                        label: Text(label),
                        selected: howMany == n,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => howMany = n),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  key: const ValueKey('review-mixed'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mixed'),
                  subtitle: const Text("Kinds in turn, so the next isn't predictable"),
                  value: mixed,
                  onChanged: (value) => setState(() => mixed = value),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('review-start'),
                  onPressed: count == 0
                      ? null
                      : () => Navigator.of(context).pop(
                          [
                            for (final card in _reviewOrder(picked, mixed: mixed).take(count))
                              card.id,
                          ].toIList(),
                        ),
                  child: const Text('Start'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// The user's puzzles, by kind: how many are due, being learnt and learnt, a review of the ones due,
/// and + to add one.
class const YourPuzzlesScreen({super.key}) extends ConsumerWidget {
  static Route<void> buildRoute() => buildScreenRoute(screen: const YourPuzzlesScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final puzzles = ref.watch(yourPuzzlesProvider).value;
    final scheme = ColorScheme.of(context);
    PuzzleCounts countsOf(Iterable<TrainingKind> kinds) {
      final all = [for (final kind in kinds) ?puzzles?.byKind[kind]];
      return (
        total: all.fold(0, (n, c) => n + c.total),
        due: all.fold(0, (n, c) => n + c.due),
        learning: all.fold(0, (n, c) => n + c.learning),
        learnt: all.fold(0, (n, c) => n + c.learnt),
      );
    }

    final missed = missedMost(ref.watch(allPuzzleCardsProvider).value ?? const IListConst([]));
    final now = DateTime.now();
    final total = countsOf(kPuzzleKinds);
    final games = countsOf([TrainingKind.mistake]);
    final imported = countsOf([TrainingKind.book, TrainingKind.imported]);
    Future<void> openBoard(Route<void> route) async {
      await Navigator.of(context).pushHidingTabBar(route);
      ref.invalidate(yourPuzzlesProvider);
    }

    return PlatformScaffold(
      appBar: PlatformAppBar(
        centerTitle: true,
        title: const Text('Your puzzles'),
        actions: [
          SemanticIconButton(
            key: const ValueKey('your-puzzles-add'),
            icon: const Icon(Icons.add),
            semanticsLabel: 'Add a puzzle',
            onPressed: () => unawaited(addPuzzle(context, ref)),
          ),
        ],
      ),
      body: ListView(
        children: [
          // The counts between an ink rule and a hairline, in cells with hairlines between them.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: DecoratedBox(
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
                    for (final (i, (n, label)) in [
                      (total.due, 'due today'),
                      (total.learning, 'learning'),
                      (total.learnt, 'learnt'),
                    ].indexed)
                      Expanded(
                        child: Container(
                          padding: EdgeInsets.fromLTRB(i == 0 ? 0 : 12, 10, 0, 10),
                          decoration: i == 0
                              ? null
                              : BoxDecoration(
                                  border: Border(left: BorderSide(color: scheme.outlineVariant)),
                                ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$n',
                                style: TextStyle(
                                  fontFamily: Mono.serif,
                                  fontSize: 24,
                                  height: 1.1,
                                  color: scheme.onSurface,
                                ),
                              ),
                              Text(
                                label,
                                maxLines: 1,
                                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: total.total == 0
                ? FilledButton.icon(
                    key: const ValueKey('your-puzzles-add-first'),
                    icon: const Icon(Icons.add),
                    label: const Text('Add a puzzle'),
                    onPressed: () => unawaited(addPuzzle(context, ref)),
                  )
                : FilledButton(
                    key: const ValueKey('your-puzzles-review'),
                    onPressed: total.due == 0 || puzzles == null
                        ? null
                        : () async {
                            // Which kinds and how many: a short session leaves the rest due.
                            final ids = await chooseReview(context, puzzles.toReview);
                            if (ids == null || !context.mounted) return;
                            await openBoard(
                              TrainingSessionScreen.buildRoute(cardIds: ids, title: 'Your puzzles'),
                            );
                          },
                    child: Text(
                      total.due == 0 ? 'Nothing due right now' : 'Review ${total.due} due',
                    ),
                  ),
          ),
          ListSection(
            header: const Text('Kinds'),
            hasLeading: true,
            children: [
              ListTile(
                key: const ValueKey('your-puzzles-games'),
                leading: const Icon(LichessIcons.crossed_swords),
                title: const Text('From your games'),
                subtitle: Text('${_countsLine(games)}\nYour mistakes'),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(FromYourGamesScreen.buildRoute()),
              ),
              ListTile(
                key: const ValueKey('your-puzzles-imported'),
                leading: const Icon(Icons.upload_outlined),
                title: const Text('Imported'),
                subtitle: Text('${_countsLine(imported)}\nScreenshots, positions and books'),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(ImportedPuzzlesScreen.buildRoute()),
              ),
            ],
          ),
          if (missed.isNotEmpty)
            ListSection(
              header: const Text('Missed most'),
              hasLeading: true,
              onHeaderTap: () => Navigator.of(context).push(MissedPuzzlesScreen.buildRoute()),
              headerTrailing: const Text('All'),
              children: [
                for (final card in missed.take(3))
                  PuzzleCardTile(card, now: now, key: ValueKey('missed-most-${card.id}')),
              ],
            ),
          Padding(
            padding: Styles.bodyPadding,
            child: Text(
              'A puzzle right comes back later and later; one missed comes back the same day. '
              'Right 3 times in a row, the last after 3 weeks or more, it counts as learnt. New '
              'puzzles come in at most $kNewCardsPerDay a day.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// The puzzles the user made (imported and from books), filtered by due, missed most or source:
/// each with its board and record; tap one to see, edit or delete it. Below, ways to add more.
class const ImportedPuzzlesScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute() => buildScreenRoute(screen: const ImportedPuzzlesScreen());

  @override
  ConsumerState<ImportedPuzzlesScreen> createState() => _ImportedPuzzlesScreenState();
}

class _ImportedPuzzlesScreenState() extends ConsumerState<ImportedPuzzlesScreen> {
  /// The chip selected: `all`, `due`, `missed`, `books`, or a [PuzzleSource] name.
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final cards = ref.watch(myPuzzleCardsProvider).value ?? const IListConst<TrainingCard>([]);
    final now = DateTime.now();
    final scheme = ColorScheme.of(context);
    bool isDue(TrainingCard card) => card.firstReviewedAt == null || !card.dueAt.isAfter(now);
    final sources = [
      for (final source in PuzzleSource.values)
        if (cards.any((c) => c.kind == TrainingKind.imported && c.sourceId == source.name)) source,
    ];
    final books = cards.where((c) => c.kind == TrainingKind.book).length;
    int countOf(PuzzleSource source) =>
        cards.where((c) => c.kind == TrainingKind.imported && c.sourceId == source.name).length;
    final shown = switch (_filter) {
      'all' => cards.toList(),
      'due' => cards.where(isDue).toList(),
      'missed' =>
        cards.where((c) => c.lapses > 0).toList()..sort((a, b) => b.lapses.compareTo(a.lapses)),
      'books' => cards.where((c) => c.kind == TrainingKind.book).toList(),
      final source =>
        cards.where((c) => c.kind == TrainingKind.imported && c.sourceId == source).toList(),
    };
    final filters = [
      ('all', 'All ${cards.length}'),
      ('due', 'Due ${cards.where(isDue).length}'),
      ('missed', 'Missed most'),
      for (final source in sources) (source.name, '${source.label} ${countOf(source)}'),
      if (books > 0) ('books', 'Books $books'),
    ];
    final title = switch (_filter) {
      'all' => 'Imported',
      'due' => 'Imported, due',
      'missed' => 'Missed most',
      'books' => 'Books',
      final source => PuzzleSource.values.asNameMap()[source]?.label ?? 'Imported',
    };
    Future<void> openBoard(Route<void> route) async {
      await Navigator.of(context).pushHidingTabBar(route);
      ref.invalidate(yourPuzzlesProvider);
      ref.invalidate(bookPuzzleSourcesProvider);
    }

    return PlatformScaffold(
      appBar: PlatformAppBar(
        centerTitle: true,
        title: const Text('Imported'),
        actions: [
          SemanticIconButton(
            key: const ValueKey('imported-add'),
            icon: const Icon(Icons.add),
            semanticsLabel: 'Add a puzzle',
            onPressed: () => unawaited(addPuzzle(context, ref)),
          ),
        ],
      ),
      body: ListView(
        children: [
          if (cards.isEmpty)
            Padding(
              padding: Styles.bodyPadding,
              child: Text(
                'No puzzles imported yet. Add one with +: from a screenshot (Chess Tempo, '
                'chess.com…), a position you set up, or a book.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (name, label) in filters)
                    PlatformChoiceChip(
                      key: ValueKey('imported-filter-$name'),
                      label: Text(label),
                      selected: _filter == name,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _filter = name),
                    ),
                ],
              ),
            ),
            if (shown.isEmpty)
              Padding(
                padding: Styles.bodyPadding,
                child: Text(
                  _filter == 'missed' ? 'None missed yet.' : 'No puzzles here.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else ...[
              ListSection(
                hasLeading: true,
                children: [
                  for (final card in shown)
                    PuzzleCardTile(card, now: now, key: ValueKey('imported-puzzle-${card.id}')),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton(
                  key: const ValueKey('imported-practise'),
                  onPressed: () => unawaited(
                    openBoard(
                      TrainingSessionScreen.buildRoute(
                        cardIds: [for (final card in shown) card.id].toIList(),
                        title: title,
                      ),
                    ),
                  ),
                  child: Text('Practise these ${shown.length}'),
                ),
              ),
            ],
          ],
          ListSection(
            header: const Text('Add'),
            hasLeading: true,
            children: [
              ListTile(
                key: const ValueKey('imported-add-picture'),
                leading: const Icon(Icons.upload_outlined),
                title: const Text('From a screenshot'),
                subtitle: const Text('Or share one to Knightly from any app'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => unawaited(showFromPictureSheet(context)),
              ),
              ListTile(
                key: const ValueKey('imported-add-book'),
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('From a book or PDF'),
                subtitle: const Text('Open it, tap a diagram'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(BooksScreen.buildRoute()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Missed most: the user's puzzles missed at least once, of every kind, the most missed first, to
/// practise outside the schedule.
class const MissedPuzzlesScreen({super.key}) extends ConsumerWidget {
  static Route<void> buildRoute() => buildScreenRoute(screen: const MissedPuzzlesScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final missed = missedMost(ref.watch(allPuzzleCardsProvider).value ?? const IListConst([]));
    final scheme = ColorScheme.of(context);
    final now = DateTime.now();
    return PlatformScaffold(
      appBar: const PlatformAppBar(centerTitle: true, title: Text('Missed most')),
      body: ListView(
        children: [
          if (missed.isEmpty)
            Padding(
              padding: Styles.bodyPadding,
              child: Text('None missed yet.', style: TextStyle(color: scheme.onSurfaceVariant)),
            )
          else ...[
            ListSection(
              hasLeading: true,
              children: [
                for (final card in missed)
                  PuzzleCardTile(card, now: now, key: ValueKey('missed-${card.id}')),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: FilledButton(
                key: const ValueKey('missed-practise'),
                onPressed: () async {
                  await Navigator.of(context).pushHidingTabBar(
                    TrainingSessionScreen.buildRoute(
                      cardIds: [for (final card in missed) card.id].toIList(),
                      title: 'Missed most',
                    ),
                  );
                  ref.invalidate(yourPuzzlesProvider);
                },
                child: Text('Practise these ${missed.length}'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
