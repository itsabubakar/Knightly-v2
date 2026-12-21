import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/view/board_editor/picture_screens.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/view/training/puzzle_detail_screen.dart';
import 'package:lichess_mobile/src/view/training/training_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_action_sheet.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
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

/// Adds a puzzle: from pictures (screenshots, a photo, a FEN pasted: read and checked on the
/// picture screens), a position set up in the board editor, or a book.
Future<void> addPuzzle(BuildContext context, WidgetRef ref) {
  final navigator = Navigator.of(context);
  Future<void> fromPosition(String? fen) async {
    final checked = await navigator.push(
      BoardEditorScreen.buildPickRoute((
        initialVariant: Variant.standard,
        initialFen: fen,
        initialOrientation: null,
      )),
    );
    if (checked != null) await navigator.push(NewPuzzleScreen.buildRoute(fen: checked));
  }

  return showAdaptiveActionSheet<void>(
    context: context,
    title: const Text('Add a puzzle'),
    actions: [
      BottomSheetAction(
        makeLabel: (context) => const Text('From a screenshot or a photo'),
        onPressed: () => unawaited(showFromPictureSheet(navigator.context)),
      ),
      BottomSheetAction(
        makeLabel: (context) => const Text('Set up a position'),
        onPressed: () => unawaited(fromPosition(null)),
      ),
      BottomSheetAction(
        makeLabel: (context) => const Text('From a book'),
        onPressed: () => navigator.push(BooksScreen.buildRoute()),
      ),
    ],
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

    final total = countsOf(kPuzzleKinds);
    final games = countsOf([TrainingKind.mistake]);
    final imported = countsOf([TrainingKind.book, TrainingKind.imported]);
    Future<void> openBoard(Route<void> route) async {
      await Navigator.of(context).pushHidingTabBar(route);
      ref.invalidate(yourPuzzlesProvider);
    }

    return PlatformScaffold(
      appBar: PlatformAppBar(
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
          Padding(
            padding: Styles.bodyPadding,
            child: Row(
              children: [
                for (final (n, label) in [
                  (total.due, 'due today'),
                  (total.learning, 'learning'),
                  (total.learnt, 'learnt'),
                ])
                  Expanded(
                    child: Column(
                      children: [
                        Text('$n', style: Styles.title),
                        Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
              ],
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
                        : () => unawaited(
                            openBoard(
                              TrainingSessionScreen.buildRoute(
                                cardIds: [for (final card in puzzles.toReview) card.id].toIList(),
                                title: 'Your puzzles',
                              ),
                            ),
                          ),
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
                leading: const Icon(Icons.extension_outlined),
                title: const Text('From your games'),
                subtitle: Text('${_countsLine(games)}\nYour mistakes and missed wins'),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(TrainingScreen.buildRoute()),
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
                    ListTile(
                      key: ValueKey('imported-puzzle-${card.id}'),
                      leading: BoardThumbnail(
                        size: 48,
                        orientation: card.orientation,
                        fen: card.fen,
                      ),
                      title: Text(card.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(puzzleRecordLine(card, now)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.of(context).push(PuzzleDetailScreen.buildRoute(card.id)),
                    ),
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
