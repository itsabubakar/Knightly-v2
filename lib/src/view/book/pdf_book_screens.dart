import 'dart:async';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/board_scan/board_scan.dart' show placementToFen;
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/board_editor/board_editor_screen.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/book/book_reader_widgets.dart';
import 'package:lichess_mobile/src/view/study_tracker/session_clock.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// The FEN of [diagram]'s position: its pieces and side to play (White when not known).
String diagramFen(PdfDiagram diagram) =>
    placementToFen(diagram.placement, diagram.toPlay == Side.black ? 'b' : 'w');

/// [diagram]'s position, null when it isn't a legal one (a misread square).
Position? diagramPosition(PdfDiagram diagram) {
  try {
    return Chess.fromSetup(Setup.parseFen(diagramFen(diagram)));
  } catch (_) {
    return null;
  }
}

/// The pages of a PDF book as thumbnails, around the page [current], with the diagrams found on
/// each outlined: a page of exercises is easy to spot. Gives the page tapped (from 0).
class const PdfPagesScreen({
  required final PdfDocument document,
  required final int current,
  required final IList<PdfDiagram> diagrams,
  super.key,
}) extends StatelessWidget {
  static Route<int> buildRoute({
    required PdfDocument document,
    required int current,
    required IList<PdfDiagram> diagrams,
  }) => buildScreenRoute<int>(
    screen: PdfPagesScreen(document: document, current: current, diagrams: diagrams),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final byPage = <int, List<PdfDiagram>>{};
    for (final diagram in diagrams) {
      (byPage[diagram.page] ??= []).add(diagram);
    }
    final pages = document.pages;
    const columns = 3;
    // Starts on the row of the page the reader is on.
    final width = MediaQuery.sizeOf(context).width;
    final aspect = pages.isEmpty ? 0.7 : pages.first.width / pages.first.height;
    final rowHeight = (width - 16) / columns / aspect + 28;
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('Pages')),
      body: GridView.builder(
        key: const ValueKey('pdf-pages'),
        controller: ScrollController(
          initialScrollOffset: math.max(0, (current ~/ columns - 1) * rowHeight),
        ),
        padding: const EdgeInsets.all(8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          childAspectRatio: aspect * 0.86,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: pages.length,
        itemBuilder: (context, index) {
          final page = pages[index];
          final found = byPage[index] ?? const <PdfDiagram>[];
          return GestureDetector(
            key: ValueKey('pdf-page-$index'),
            onTap: () => Navigator.of(context).pop(index),
            child: Column(
              children: [
                Expanded(
                  child: AspectRatio(
                    aspectRatio: page.width / page.height,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: index == current
                            ? Border.all(color: scheme.primary, width: 3)
                            : Border.all(color: scheme.outlineVariant),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) => Stack(
                          children: [
                            Positioned.fill(
                              child: PdfPageView(
                                document: document,
                                pageNumber: index + 1,
                                maximumDpi: 72,
                                decoration: const BoxDecoration(color: Color(0xFFFFFFFF)),
                              ),
                            ),
                            for (final d in found)
                              Positioned(
                                left: d.box.left * constraints.maxWidth,
                                top: d.box.top * constraints.maxHeight,
                                width: d.box.width * constraints.maxWidth,
                                height: d.box.height * constraints.maxHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: scheme.primary, width: 1.5),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    '${index + 1}',
                    if (index == current) 'here',
                    if (found.isNotEmpty) '${found.length} ▦',
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: index == current ? FontWeight.w700 : null,
                    color: index == current ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Which diagrams All diagrams shows.
enum _DiagramFilter() {
  all,
  puzzles,
  toCheck,
}

/// Every diagram found in a PDF book, as a grid, without paging through it: a tick on those already
/// puzzles, a ? on those with a square to check. Gives the diagram tapped.
class const PdfDiagramsScreen({required final String bookId, super.key})
    extends ConsumerStatefulWidget {
  static Route<PdfDiagram> buildRoute({required String bookId}) =>
      buildScreenRoute<PdfDiagram>(screen: PdfDiagramsScreen(bookId: bookId));

  @override
  ConsumerState<PdfDiagramsScreen> createState() => _PdfDiagramsScreenState();
}

class _PdfDiagramsScreenState() extends ConsumerState<PdfDiagramsScreen> {
  _DiagramFilter _filter = _DiagramFilter.all;

  @override
  Widget build(BuildContext context) {
    final diagrams =
        ref.watch(bookDiagramsProvider(widget.bookId)).value ?? const IListConst<PdfDiagram>([]);
    final lastDiagram = ref.watch(bookLastDiagramProvider(widget.bookId)).value;
    final puzzleIds =
        ref.watch(bookPuzzleIdsProvider(widget.bookId)).value ?? const ISetConst<String>({});
    bool isPuzzle(PdfDiagram d) => puzzleIds.contains(bookPuzzleId(widget.bookId, diagramFen(d)));
    final puzzles = diagrams.where(isPuzzle).length;
    final toCheck = diagrams.where((d) => !d.sure).length;
    final shown = [
      for (final d in diagrams)
        if (switch (_filter) {
          _DiagramFilter.all => true,
          _DiagramFilter.puzzles => isPuzzle(d),
          _DiagramFilter.toCheck => !d.sure,
        })
          d,
    ];
    final scheme = ColorScheme.of(context);
    const columns = 3;
    final size = (MediaQuery.sizeOf(context).width - 16 - 8 * (columns - 1)) / columns;
    return PlatformScaffold(
      appBar: PlatformAppBar(title: Text('All diagrams · ${diagrams.length}')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (filter, label) in [
                  (_DiagramFilter.all, 'All'),
                  (_DiagramFilter.puzzles, 'Puzzles $puzzles'),
                  (_DiagramFilter.toCheck, 'To check $toCheck'),
                ])
                  ChoiceChip(
                    key: ValueKey('diagrams-filter-${filter.name}'),
                    label: Text(label),
                    selected: _filter == filter,
                    onSelected: (_) => setState(() => _filter = filter),
                  ),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Padding(
                      padding: Styles.bodyPadding,
                      child: Text(
                        diagrams.isEmpty
                            ? 'No diagrams found yet: they are found while the book is open.'
                            : 'None here.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(8),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: size / (size + 22),
                    ),
                    itemCount: shown.length,
                    itemBuilder: (context, index) {
                      final d = shown[index];
                      final puzzle = isPuzzle(d);
                      return GestureDetector(
                        key: ValueKey('diagrams-${d.page}-${d.index}'),
                        onTap: () => Navigator.of(context).pop(d),
                        child: Column(
                          children: [
                            BoardThumbnail(
                              size: size,
                              orientation: d.toPlay ?? d.orientation,
                              fen: diagramFen(d),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!d.sure)
                                  Text(
                                    '? ',
                                    style: TextStyle(
                                      color: scheme.error,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                if (puzzle)
                                  Icon(Icons.check_circle, size: 14, color: scheme.primary),
                                // The last diagram, marked by the user.
                                if (lastDiagram == pdfDiagramMark(d.page, d.index))
                                  const Padding(
                                    padding: EdgeInsets.only(left: 2),
                                    child: LastDiagramDot(),
                                  ),
                                Text(
                                  ' p ${d.page + 1}',
                                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Makes puzzles of the diagrams of a page in one go: each diagram's move to find, from the engine,
/// to tick or untick, then saved together.
Future<void> showMakePuzzles(
  BuildContext context, {
  required String bookId,
  required String bookTitle,
  required int page,
  required IList<PdfDiagram> diagrams,
}) => showAdaptiveBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
  builder: (context) =>
      MakePuzzlesSheet(bookId: bookId, bookTitle: bookTitle, page: page, diagrams: diagrams),
);

/// What a page's diagram can be as a puzzle.
sealed class const _Exercise();

/// Its side to play isn't known.
class const _WhoPlays() extends _Exercise;

/// It isn't a legal position as read.
class const _NotLegal() extends _Exercise;

/// It's a puzzle already.
class const _AlreadyPuzzle() extends _Exercise;

/// Its move to find is being looked for.
class const _Finding() extends _Exercise;

/// The engine found no move.
class const _NoMove() extends _Exercise;

/// Its move to find, in [position].
class const _Found(final Position position, final Move move) extends _Exercise;

/// The diagrams of a page into puzzles: each with its move to find, or why it can't be one.
class const MakePuzzlesSheet({
  required final String bookId,
  required final String bookTitle,
  required final int page,
  required final IList<PdfDiagram> diagrams,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<MakePuzzlesSheet> createState() => _MakePuzzlesSheetState();
}

class _MakePuzzlesSheetState() extends ConsumerState<MakePuzzlesSheet> {
  late final List<_Exercise> _exercises;
  final Set<int> _ticked = {};
  bool _saving = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    final puzzleIds =
        ref.read(bookPuzzleIdsProvider(widget.bookId)).value ?? const ISetConst<String>({});
    _exercises = [
      for (final d in widget.diagrams)
        if (d.toPlay == null)
          const _WhoPlays()
        else if (diagramPosition(d) == null)
          const _NotLegal()
        else if (puzzleIds.contains(bookPuzzleId(widget.bookId, diagramFen(d))))
          const _AlreadyPuzzle()
        else
          const _Finding(),
    ];
    unawaited(_findMoves());
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Finds the move of each diagram, one after the other (the engine does one at a time).
  Future<void> _findMoves() async {
    for (final (i, d) in widget.diagrams.indexed) {
      if (_disposed) return;
      if (_exercises[i] is! _Finding) continue;
      final position = diagramPosition(d)!;
      final move = await findBestMove(ref, position, id: 'book-puzzles-${widget.bookId}');
      if (_disposed) return;
      setState(() {
        _exercises[i] = move == null ? const _NoMove() : _Found(position, move);
        if (move != null) _ticked.add(i);
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final puzzles = ref.read(bookPuzzlesProvider);
    var saved = 0;
    for (final i in _ticked.toList()..sort()) {
      if (_exercises[i] case _Found(:final position, :final move)) {
        final ok = await puzzles.save(
          bookId: widget.bookId,
          position: position,
          answer: move,
          title: widget.bookTitle,
          where: 'p. ${widget.page + 1}, diagram ${widget.diagrams[i].index + 1}',
        );
        if (!ok) break;
        saved++;
      }
    }
    if (!mounted) return;
    final messenger = SnackBarPresenter.of(context);
    Navigator.of(context).pop();
    messenger.show(
      saved == 0
          ? 'Sign in to keep puzzles.'
          : '$saved ${saved == 1 ? 'puzzle' : 'puzzles'} saved: they come up in Training, a few '
                'new ones a day.',
      type: saved == 0 ? SnackBarType.info : SnackBarType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final finding = _exercises.any((e) => e is _Finding);
    final figurines = ref.watch(bookReaderSettingsProvider.select((s) => s.figurines));
    return BottomSheetScrollableContainer(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('Page ${widget.page + 1} into puzzles', style: Styles.title),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            "The move to find is the engine's, checked on the phone. Untick what isn't an "
            'exercise.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
        for (final (i, d) in widget.diagrams.indexed)
          CheckboxListTile.adaptive(
            key: ValueKey('make-puzzle-$i'),
            value: _ticked.contains(i),
            onChanged: _exercises[i] is _Found && !_saving
                ? (on) => setState(() => on == true ? _ticked.add(i) : _ticked.remove(i))
                : null,
            secondary: BoardThumbnail(
              size: 48,
              orientation: d.toPlay ?? d.orientation,
              fen: diagramFen(d),
            ),
            title: Text(
              [
                'Diagram ${d.index + 1}',
                switch (d.toPlay) {
                  Side.white => 'White to play',
                  Side.black => 'Black to play',
                  null => 'Who plays?',
                },
              ].join(' · '),
            ),
            subtitle: Text(switch (_exercises[i]) {
              _WhoPlays() => 'Open it to say who plays first',
              _NotLegal() => 'Not a legal position as read: open it and fix it',
              _AlreadyPuzzle() => 'Already a puzzle',
              _Finding() => 'Finding the move…',
              _NoMove() => 'No move found',
              _Found(:final position, :final move) => () {
                final san = position.makeSan(move).$2;
                final number = position.fullmoves;
                final label = position.turn == Side.white ? '$number. $san' : '$number… $san';
                return figurines ? withFigurines(label) : label;
              }(),
            }),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            key: const ValueKey('make-puzzles-save'),
            onPressed: _ticked.isEmpty || _saving ? null : () => unawaited(_save()),
            child: Text(
              finding && _ticked.isEmpty
                  ? 'Finding the moves…'
                  : 'Save ${_ticked.length} ${_ticked.length == 1 ? 'puzzle' : 'puzzles'}',
            ),
          ),
        ),
      ],
    );
  }
}

/// A diagram of a PDF book opened on a board, a screen of its own: its side to play and how it was
/// read, the board (moves can be tried on it), ‹ › through the book's diagrams, and Puzzle, Analyse,
/// vs computer and Fix. A diagram to check first (a square read without being sure, or no side to
/// play) asks for that in place of the actions.
class const PdfDiagramScreen({
  required final String bookId,
  required final String bookTitle,
  required final PdfDiagram diagram,

  /// Called with each diagram shown, to show it on the page behind.
  required final ValueChanged<PdfDiagram> onShown,

  /// The time reading the book, counted by the reader's clock below: shown here too.
  final ValueListenable<Duration>? readingTime,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({
    required String bookId,
    required String bookTitle,
    required PdfDiagram diagram,
    required ValueChanged<PdfDiagram> onShown,
    ValueListenable<Duration>? readingTime,
  }) => buildScreenRoute(
    screen: PdfDiagramScreen(
      bookId: bookId,
      bookTitle: bookTitle,
      diagram: diagram,
      onShown: onShown,
      readingTime: readingTime,
    ),
  );

  @override
  ConsumerState<PdfDiagramScreen> createState() => _PdfDiagramScreenState();
}

class _PdfDiagramScreenState() extends ConsumerState<PdfDiagramScreen> {
  /// The diagram shown: its page and place on the page.
  late ({int page, int index}) _at = (page: widget.diagram.page, index: widget.diagram.index);

  /// The side the board is seen from, once flipped; else the side to play.
  Side? _orientation;

  /// Whether the book is being closed from here: the diagram then stays the one open, to open
  /// again with the book.
  bool _closingBook = false;

  late final BookLibrary _library;

  @override
  void initState() {
    super.initState();
    _library = ref.read(bookLibraryProvider);
    _keepOpen(widget.diagram);
  }

  /// Keeps [diagram] as the one open in the book.
  void _keepOpen(PdfDiagram diagram) => unawaited(
    _library.setOpenDiagram(widget.bookId, pdfDiagramMark(diagram.page, diagram.index)),
  );

  void _show(PdfDiagram diagram) {
    setState(() {
      _at = (page: diagram.page, index: diagram.index);
      _orientation = null;
    });
    _keepOpen(diagram);
    widget.onShown(diagram);
  }

  /// Closes the book from the diagram: it opens on it next time.
  void _closeBook() {
    _closingBook = true;
    Navigator.of(context)
      ..pop()
      ..pop();
  }

  /// Fixes [diagram]'s position in the board editor: the position used is kept, its squares checked.
  Future<void> _fix(PdfDiagram diagram, Side orientation) async {
    final library = ref.read(bookLibraryProvider);
    final fen = await Navigator.of(context).push(
      BoardEditorScreen.buildPickRoute((
        initialVariant: Variant.standard,
        initialFen: diagramFen(diagram),
        initialOrientation: orientation,
      )),
    );
    if (fen == null) return;
    final parts = fen.split(' ');
    await library.checkDiagram(widget.bookId, diagram.page, diagram.index, placement: parts.first);
    // The side to play set in the editor.
    if (parts.length > 1) {
      final toPlay = parts[1] == 'b' ? Side.black : Side.white;
      if (toPlay != diagram.toPlay) {
        await library.setDiagramToPlay(widget.bookId, diagram.page, diagram.index, toPlay);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final diagrams =
        ref.watch(bookDiagramsProvider(widget.bookId)).value ?? const IListConst<PdfDiagram>([]);
    final figurines = ref.watch(bookReaderSettingsProvider.select((s) => s.figurines));
    final library = ref.read(bookLibraryProvider);
    final lastDiagram = ref.watch(bookLastDiagramProvider(widget.bookId)).value;
    final at = diagrams.indexWhere((d) => d.page == _at.page && d.index == _at.index);
    final diagram = at < 0 ? widget.diagram : diagrams[at];
    final orientation = _orientation ?? diagram.toPlay ?? diagram.orientation;
    final squares = diagram.unsure.join(', ').replaceFirst(RegExp(r', (?=[^,]*$)'), ' and ');
    final toCheck = !diagram.sure || diagram.toPlay == null;
    final sidePlaying = switch (diagram.toPlay) {
      Side.white => 'White to play',
      Side.black => 'Black to play',
      null => null,
    };
    final status = !diagram.sure
        ? (
            title: 'Is this the position?',
            subtitle: diagram.unsure.isEmpty
                ? 'Check it against the page'
                : '${diagram.unsure.length} ${diagram.unsure.length == 1 ? 'square' : 'squares'} '
                      'to check: $squares, circled',
          )
        : (
            title: sidePlaying ?? 'Who plays?',
            subtitle: sidePlaying == null
                ? "The page doesn't say: pick the side to play"
                : 'Read from the page · sure of every square',
          );
    final scheme = ColorScheme.of(context);
    return PopScope(
      // Back to the page: no diagram open any more.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_closingBook) unawaited(_library.setOpenDiagram(widget.bookId, null));
      },
      child: PlatformScaffold(
        appBar: PlatformAppBar(
          leading: SemanticIconButton(
            key: const ValueKey('diagram-close'),
            icon: const Icon(Icons.close),
            semanticsLabel: 'Back to the page',
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text('Diagram ${diagram.index + 1} · p ${diagram.page + 1}'),
          actions: [
            SemanticIconButton(
              key: const ValueKey('diagram-close-book'),
              icon: const Icon(Icons.logout_outlined),
              semanticsLabel: 'Close the book here',
              onPressed: _closeBook,
            ),
            LastDiagramButton(
              marked: lastDiagram == pdfDiagramMark(diagram.page, diagram.index),
              onPressed: () => unawaited(
                library.toggleLastDiagram(
                  widget.bookId,
                  pdfDiagramMark(diagram.page, diagram.index),
                ),
              ),
            ),
            SemanticIconButton(
              key: const ValueKey('diagram-flip'),
              icon: const Icon(Icons.swap_vert),
              semanticsLabel: 'Flip the board',
              onPressed: () => setState(() => _orientation = orientation.opposite),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: BookBoardPanel(
            fullScreen: true,
            bookId: widget.bookId,
            fen: diagramFen(diagram),
            // A puzzle needs the side to play.
            bookTitle: diagram.toPlay != null ? widget.bookTitle : null,
            place: 'p. ${diagram.page + 1}',
            marked: {for (final name in diagram.unsure) ?Square.parse(name)}.toISet(),
            status: status,
            check: toCheck
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'TO PLAY',
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: 1.2,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SegmentedButton<Side>(
                          key: const ValueKey('diagram-to-play'),
                          showSelectedIcon: false,
                          emptySelectionAllowed: true,
                          segments: const [
                            ButtonSegment(
                              value: Side.white,
                              label: Text('White', key: ValueKey('diagram-to-play-white')),
                            ),
                            ButtonSegment(
                              value: Side.black,
                              label: Text('Black', key: ValueKey('diagram-to-play-black')),
                            ),
                          ],
                          selected: {?diagram.toPlay},
                          onSelectionChanged: (sides) {
                            if (sides.isEmpty) return;
                            setState(() => _orientation = null);
                            unawaited(
                              library.setDiagramToPlay(
                                widget.bookId,
                                diagram.page,
                                diagram.index,
                                sides.first,
                              ),
                            );
                          },
                        ),
                        if (!diagram.sure) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  key: const ValueKey('diagram-edit'),
                                  onPressed: () => unawaited(_fix(diagram, orientation)),
                                  child: const Text('Fix a square'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton(
                                  key: const ValueKey('diagram-right'),
                                  onPressed: diagram.toPlay == null
                                      ? null
                                      : () => unawaited(
                                          library.checkDiagram(
                                            widget.bookId,
                                            diagram.page,
                                            diagram.index,
                                          ),
                                        ),
                                  child: const Text("It's right"),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  )
                : null,
            onFix: () => unawaited(_fix(diagram, orientation)),
            orientation: orientation,
            figurines: figurines,
            onClose: () => Navigator.of(context).pop(),
            onFlip: () => setState(() => _orientation = orientation.opposite),
            onPrevious: at > 0 ? () => _show(diagrams[at - 1]) : null,
            onNext: at >= 0 && at < diagrams.length - 1 ? () => _show(diagrams[at + 1]) : null,
            // The time reading the book, as on its page.
            clock: switch (widget.readingTime) {
              final time? => SessionTime(time: time),
              null => null,
            },
          ),
        ),
      ),
    );
  }
}
