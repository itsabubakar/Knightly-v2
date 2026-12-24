import 'dart:async';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart'
    show kMaxStopwatchDuration;
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/book/book_import_screen.dart';
import 'package:lichess_mobile/src/view/book/book_note_dialog.dart';
import 'package:lichess_mobile/src/view/book/book_reader_widgets.dart';
import 'package:lichess_mobile/src/view/study_tracker/session_clock.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// A book opened for reading: its text, with the moves underlined and the diagrams marked. Tapping
/// a move (or a diagram after one) shows its position on a board above the text; the board then
/// steps through the moves in the text's order.
class const BookReaderScreen({
  required final String bookId,

  /// The block of the book's text to start at: where the reader was.
  final int position = 0,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({required String bookId, int position = 0}) => buildScreenRoute(
    screen: BookReaderScreen(bookId: bookId, position: position),
  );

  @override
  ConsumerState<BookReaderScreen> createState() => _BookReaderScreenState();
}

class _BookReaderScreenState() extends ConsumerState<BookReaderScreen> {
  final _scroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  late final BookLibrary _library;

  /// The move shown on the board (its index in the book's moves), null when the board is closed.
  int? _move;
  Side _orientation = Side.white;

  /// The first block of the text on screen.
  late int _visibleBlock = widget.position;

  /// The diagram last tapped (its block), for the footer's dot that marks the last diagram.
  int? _diagramBlock;

  /// The block last saved as where the reader is.
  late int _savedBlock = widget.position;
  Timer? _saveTimer;

  /// Whether the screen is kept on while the book is open, as set.
  bool _keepingScreenOn = false;

  @override
  void initState() {
    super.initState();
    _library = ref.read(bookLibraryProvider);
    unawaited(_library.markOpened(widget.bookId));
    _positions.itemPositions.addListener(_onScroll);
    // Keep the screen on, as set.
    ref.listenManual(bookReaderSettingsProvider.select((s) => s.keepScreenOn), (_, on) {
      _keepingScreenOn = on;
      unawaited(on ? WakelockPlus.enable() : WakelockPlus.disable());
    }, fireImmediately: true);
    // The board left open when the book was closed, opened again once the book is there.
    ref.listenManual(openedBookProvider(widget.bookId), (previous, opened) {
      final book = opened.value;
      if (previous?.value != null || book == null) return;
      unawaited(() async {
        final open = await _library.openDiagram(widget.bookId);
        final move = open != null && open.startsWith('move:')
            ? int.tryParse(open.substring('move:'.length))
            : null;
        if (move != null && move < book.text.moves.length && mounted) _showMove(book.text, move);
      }());
    }, fireImmediately: true);
    // Back where the reader was: said once the book is there.
    if (widget.position > 0) {
      ref.listenManual(openedBookProvider(widget.bookId), (previous, opened) {
        final book = opened.value;
        if (previous?.value == null && book != null) {
          final percent = widget.position * 100 ~/ math.max(1, book.book.blocks.length);
          showSnackBar(
            context,
            'Back where you left off · $percent %',
            duration: const Duration(seconds: 2),
          );
        }
      }, fireImmediately: true);
    }
  }

  @override
  void dispose() {
    _positions.itemPositions.removeListener(_onScroll);
    _saveTimer?.cancel();
    if (_keepingScreenOn) unawaited(WakelockPlus.disable());
    if (_visibleBlock != _savedBlock) {
      unawaited(_library.savePosition(widget.bookId, _visibleBlock));
    }
    super.dispose();
  }

  void _onScroll() {
    final visible = _positions.itemPositions.value.where((p) => p.itemTrailingEdge > 0);
    if (visible.isEmpty) return;
    final first = visible.map((p) => p.index).reduce(math.min);
    if (first == _visibleBlock) return;
    setState(() => _visibleBlock = first);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () {
      _savedBlock = first;
      unawaited(_library.savePosition(widget.bookId, first));
    });
  }

  /// Shows the move [index] on the board, scrolling the text to it when it's off screen.
  void _showMove(BookText text, int index) {
    final block = text.moves[index].block;
    setState(() => _move = index);
    // The board open when the book is closed opens again with it.
    unawaited(_library.setOpenDiagram(widget.bookId, 'move:$index'));
    final onScreen = _positions.itemPositions.value.any(
      (p) => p.index == block && p.itemLeadingEdge >= 0 && p.itemTrailingEdge <= 1,
    );
    if (!onScreen && _scroll.isAttached) {
      unawaited(
        _scroll.scrollTo(
          index: block,
          alignment: 0.15,
          duration: const Duration(milliseconds: 250),
        ),
      );
    }
  }

  /// Writes or changes the note on the move [move] of [text].
  Future<void> _editNote(BookText text, int move) async {
    final label = moveLabel(text.moves[move].line);
    final notes = ref.read(bookNotesProvider(widget.bookId)).value;
    final note = await showBookNoteDialog(context, label: label, initial: notes?[move]?.note);
    if (note == null) return;
    await _library.saveNote(
      widget.bookId,
      move: move,
      label: label,
      place: text.moves[move].block,
      note: note,
    );
  }

  void _jumpTo(int block) {
    if (_scroll.isAttached) _scroll.jumpTo(index: block);
  }

  /// The heading of the part of [opened] that the block [block] is in, if any: its block and text.
  ({int block, String text})? _headingOf(OpenedBook opened, int block) {
    for (var i = math.min(block, opened.book.blocks.length - 1); i >= 0; i--) {
      final b = opened.book.blocks[i];
      if (b.heading) return (block: i, text: b.text);
    }
    return null;
  }

  String _percentAt(OpenedBook opened, int block) =>
      '${block * 100 ~/ math.max(1, opened.book.blocks.length)} %';

  Future<void> _showContents(OpenedBook opened) {
    final headings = [
      for (final (i, block) in opened.book.blocks.indexed)
        if (block.heading) (block: i, text: block.text),
    ];
    final here = _headingOf(opened, _visibleBlock)?.block;
    final bookmarks = ref.read(bookBookmarksProvider(widget.bookId)).value ?? const IListConst([]);
    final notes = ref.read(bookNotesProvider(widget.bookId)).value?.values ?? const <BookNote>[];
    final figurines = ref.read(bookReaderSettingsProvider).figurines;
    final title = _titleOf(ref.read(libraryProvider).value);
    return showAdaptiveBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
      builder: (context) => BookContentsSheet(
        contents: [
          for (final heading in headings)
            ListTile(
              title: Text(heading.text, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: heading.block == here ? const Text('You are here') : null,
              selected: heading.block == here,
              trailing: Text(_percentAt(opened, heading.block)),
              onTap: () {
                Navigator.of(context).pop();
                _jumpTo(heading.block);
              },
            ),
        ],
        footer: [
          const Divider(),
          ListTile(
            key: const ValueKey('book-make-study'),
            leading: const Icon(Icons.school_outlined),
            title: const Text('Make a study from this book'),
            subtitle: const Text('One chapter per game, on lichess'),
            onTap: () async {
              final navigator = Navigator.of(context);
              final bytes = await ref
                  .read(bookLibraryProvider)
                  .fileOf(widget.bookId, format: 'epub')
                  .readAsBytes();
              navigator.pop();
              if (!mounted) return;
              await Navigator.of(this.context).push(
                BookImportScreen.buildRoute(book: (name: '${title ?? 'Book'}.epub', bytes: bytes)),
              );
            },
          ),
        ],
        bookmarks: [
          for (final block in bookmarks)
            ListTile(
              leading: const Icon(Icons.star),
              title: Text(
                opened.book.blocks[block].text.isEmpty
                    ? 'A diagram'
                    : opened.book.blocks[block].text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [?_headingOf(opened, block)?.text, _percentAt(opened, block)].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.of(context).pop();
                _jumpTo(block);
              },
            ),
        ],
        notes: [
          for (final note in notes)
            ListTile(
              leading: const Icon(Icons.edit_note),
              title: Text(
                '${bookMoveLabel(note.label, figurines: figurines)}: ${note.note}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_percentAt(opened, note.place)),
              onTap: () {
                Navigator.of(context).pop();
                _jumpTo(note.place);
                if (note.move < opened.text.moves.length) _showMove(opened.text, note.move);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _search(OpenedBook opened) async {
    final hit = await showBookSearch(
      context,
      places: [
        for (final (i, block) in opened.book.blocks.indexed)
          if (block.text.isNotEmpty) (place: i, text: block.text),
      ].toIList(),
      moves: [
        for (final (i, move) in opened.text.moves.indexed)
          (move: i, san: move.line.last, place: move.block),
      ].toIList(),
      placeLabel: (block) =>
          [?_headingOf(opened, block)?.text, _percentAt(opened, block)].join(' · '),
    );
    if (hit == null || !mounted) return;
    _jumpTo(hit.place);
    if (hit.move case final move?) _showMove(opened.text, move);
  }

  String? _titleOf(IList<LibraryBook>? books) =>
      books?.where((b) => b.id == widget.bookId).firstOrNull?.title;

  @override
  Widget build(BuildContext context) {
    final opened = ref.watch(openedBookProvider(widget.bookId));
    final bookmarks = ref.watch(bookBookmarksProvider(widget.bookId)).value;
    final settings = ref.watch(bookReaderSettingsProvider);
    final notes = ref.watch(bookNotesProvider(widget.bookId)).value ?? const IMapConst({});
    final title = _titleOf(ref.watch(libraryProvider).value);
    final scheme = ColorScheme.of(context);
    final page = bookPageColors(settings.page);
    final bookmarked = bookmarks?.contains(_visibleBlock) ?? false;
    final lastDiagram = ref.watch(bookLastDiagramProvider(widget.bookId)).value;
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(title ?? 'Book', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (opened case AsyncData(:final value))
            SemanticIconButton(
              key: const ValueKey('book-search'),
              icon: const Icon(Icons.search),
              semanticsLabel: 'Search the book',
              onPressed: () => unawaited(_search(value)),
            ),
          SemanticIconButton(
            key: const ValueKey('book-settings'),
            icon: const Icon(Icons.text_fields),
            semanticsLabel: 'Reader settings',
            onPressed: () => unawaited(showBookReaderSettings(context, pdf: false)),
          ),
          if (opened case AsyncData(:final value))
            SemanticIconButton(
              key: const ValueKey('book-contents'),
              icon: const Icon(Icons.toc),
              semanticsLabel: 'Contents, bookmarks and notes',
              onPressed: () => unawaited(_showContents(value)),
            ),
        ],
      ),
      body: switch (opened) {
        AsyncData(value: final book) => Column(
          children: [
            if (_move case final move?)
              BookBoardPanel(
                bookId: widget.bookId,
                line: book.text.moves[move].line,
                bookTitle: title ?? 'Book',
                orientation: _orientation,
                figurines: settings.figurines,
                onClose: () {
                  setState(() => _move = null);
                  unawaited(_library.setOpenDiagram(widget.bookId, null));
                },
                onFlip: () => setState(() => _orientation = _orientation.opposite),
                onPrevious: move > 0 ? () => _showMove(book.text, move - 1) : null,
                onNext: move < book.text.moves.length - 1
                    ? () => _showMove(book.text, move + 1)
                    : null,
                nextMove: nextBookMove(book.text, move),
                bookLine: bookLineAfter(book.text, move),
                details: BookMoveNote(
                  note: notes[move]?.note,
                  onEdit: () => unawaited(_editNote(book.text, move)),
                ),
              ),
            Expanded(
              child: ColoredBox(
                color: page.background,
                child: ScrollablePositionedList.builder(
                  key: const ValueKey('book-text'),
                  itemCount: book.book.blocks.length,
                  initialScrollIndex: widget.position.clamp(
                    0,
                    math.max(0, book.book.blocks.length - 1),
                  ),
                  itemScrollController: _scroll,
                  itemPositionsListener: _positions,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  itemBuilder: (context, index) {
                    final block = book.book.blocks[index];
                    final baseSize = 16.0 * settings.textScale;
                    if (block.image case final path?) {
                      final bytes = book.book.images[path];
                      final diagram = diagramMove(book.text, index);
                      final width = math.min(MediaQuery.sizeOf(context).width * 0.7, 320.0);
                      final diagramLine = diagram == null ? null : book.text.moves[diagram].line;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            GestureDetector(
                              key: ValueKey('book-diagram-$index'),
                              onTap: () {
                                setState(() => _diagramBlock = index);
                                if (diagram != null) _showMove(book.text, diagram);
                              },
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  if (bytes != null)
                                    Image.memory(bytes, width: width, fit: BoxFit.contain)
                                  else
                                    SizedBox(width: width, height: width),
                                  if (lastDiagram == '$index')
                                    const Positioned(top: -7, left: -7, child: LastDiagramDot()),
                                  if (diagram != null)
                                    Positioned(
                                      top: -8,
                                      right: -8,
                                      child: CircleAvatar(
                                        radius: 13,
                                        backgroundColor: scheme.primary,
                                        child: Icon(
                                          Icons.search,
                                          size: 16,
                                          color: scheme.onPrimary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (diagramLine != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'After ${settings.figurines ? withFigurines(moveLabel(diagramLine)) : moveLabel(diagramLine)} · '
                                  '${diagramLine.length.isEven ? 'White' : 'Black'} to play',
                                  style: TextStyle(
                                    fontSize: 12 * settings.textScale,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }
                    final style = TextStyle(
                      fontFamily: Mono.serif,
                      fontSize: block.heading ? baseSize * 1.3 : baseSize,
                      fontWeight: block.heading ? FontWeight.w600 : FontWeight.normal,
                      height: 1.5,
                      color: page.text,
                    );
                    return Padding(
                      padding: EdgeInsets.only(top: block.heading ? 20 : 0, bottom: 12),
                      child: Text.rich(
                        TextSpan(
                          style: style,
                          children: [
                            for (final span in book.text.spans[index])
                              if (span.move case final move?)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.baseline,
                                  baseline: TextBaseline.alphabetic,
                                  child: GestureDetector(
                                    key: ValueKey('book-move-$move'),
                                    onTap: () => _showMove(book.text, move),
                                    onLongPress: () => unawaited(_editNote(book.text, move)),
                                    child: Text(
                                      [
                                        if (settings.figurines)
                                          withFigurines(span.text)
                                        else
                                          span.text,
                                        // A move with a note.
                                        if (notes.containsKey(move)) '✎',
                                      ].join(),
                                      style: style.copyWith(
                                        fontFamily: Mono.sans,
                                        fontSize: style.fontSize! * 0.9,
                                        fontWeight: FontWeight.w600,
                                        backgroundColor: move == _move
                                            ? scheme.primary.withValues(alpha: 0.25)
                                            : null,
                                        decoration: TextDecoration.underline,
                                        decorationStyle: TextDecorationStyle.dotted,
                                        decorationColor: scheme.primary,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                TextSpan(text: span.text),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            BookReaderFooter(
              text: [
                ?_headingOf(book, _visibleBlock)?.text,
                _percentAt(book, _visibleBlock),
              ].join(' · '),
              bookmarked: bookmarked,
              onBookmark: () => unawaited(_library.toggleBookmark(widget.bookId, _visibleBlock)),
              // Reading counts as study time, as a study does.
              clock: const SessionClock(
                category: Discipline.strategy,
                limit: kMaxStopwatchDuration,
              ),
              lastDiagram: Builder(
                builder: (context) {
                  // The diagram to mark: the one last tapped if it's on screen, else the first on
                  // screen.
                  final onScreen = [
                    for (final p in _positions.itemPositions.value)
                      if (p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1) p.index,
                  ]..sort();
                  final toMark = onScreen.contains(_diagramBlock)
                      ? _diagramBlock
                      : onScreen.where((i) => book.book.blocks[i].image != null).firstOrNull;
                  return LastDiagramButton(
                    marked: toMark != null && lastDiagram == '$toMark',
                    onPressed: toMark == null
                        ? null
                        : () => unawaited(_library.toggleLastDiagram(widget.bookId, '$toMark')),
                  );
                },
              ),
            ),
          ],
        ),
        AsyncError(:final error) => Center(
          child: Padding(
            padding: Styles.bodyPadding,
            child: Text("Knightly couldn't open this book.\n$error", textAlign: TextAlign.center),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }
}
