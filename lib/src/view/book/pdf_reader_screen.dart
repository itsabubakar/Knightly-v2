import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagram_finder.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/book/pdf_text.dart';
import 'package:lichess_mobile/src/model/progression/xp_rules.dart';
import 'package:lichess_mobile/src/model/study_tracker/study_tracker.dart'
    show kMaxStopwatchDuration;
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/book/book_note_dialog.dart';
import 'package:lichess_mobile/src/view/book/book_reader_widgets.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';
import 'package:lichess_mobile/src/view/study_tracker/session_clock.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// A PDF book opened for reading: its pages as printed. When the PDF has text, the moves in it are
/// found and can be tapped: the move's position shows on a board above the pages, which then steps
/// through the moves in the text's order, as in the EPUB reader.
class const PdfReaderScreen({
  required final String bookId,

  /// The page to start at (from 0): where the reader was.
  final int page = 0,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({required String bookId, int page = 0}) => buildScreenRoute(
    screen: PdfReaderScreen(bookId: bookId, page: page),
  );

  @override
  ConsumerState<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState() extends ConsumerState<PdfReaderScreen> {
  final _controller = PdfViewerController();
  late final BookLibrary _library;

  /// The moves found in the PDF's text, null until they are.
  PdfBookText? _text;

  /// The moves printed on each page (from 0), by their index in the text's moves.
  Map<int, List<int>> _movesByPage = const {};

  /// How far finding the moves has got, from 0 to 1.
  double _finding = 0;

  /// The PDF's own contents, if it has some.
  List<PdfOutlineNode> _outline = const [];

  /// The move shown on the board (its index in the text's moves), null when it isn't one.
  int? _move;

  /// The diagram shown on the board (its page and place on the page), null when it isn't one.
  ({int page, int index})? _diagram;
  Side _orientation = Side.white;

  /// The pages' texts and heights (in points), once read.
  List<PdfPageChars>? _pageTexts;
  List<Size> _pageSizes = const [];

  /// How far finding the diagrams has got: the pages searched and to search; null when not
  /// searching.
  ({int done, int total})? _findingDiagrams;

  /// The page on screen (from 0), and the page last saved as where the reader is.
  late int _page = widget.page;
  late int _savedPage = widget.page;
  Timer? _saveTimer;

  /// Whether the screen is kept on while the book is open, as set.
  bool _keepingScreenOn = false;
  bool _disposed = false;

  /// The time reading, from the footer's clock: shown on a diagram opened above.
  final _readingTime = ValueNotifier(Duration.zero);

  @override
  void initState() {
    super.initState();
    _library = ref.read(bookLibraryProvider);
    unawaited(_library.markOpened(widget.bookId));
    // Keeps the diagram finder (and the board scanner's model) while the book is open.
    ref.listenManual(pdfDiagramFinderProvider, (_, _) {});
    // Keep the screen on, as set.
    ref.listenManual(bookReaderSettingsProvider.select((s) => s.keepScreenOn), (_, on) {
      _keepingScreenOn = on;
      unawaited(on ? WakelockPlus.enable() : WakelockPlus.disable());
    }, fireImmediately: true);
    unawaited(_reopenDiagram());
  }

  /// Opens again the diagram left open when the book was closed.
  Future<void> _reopenDiagram() async {
    final mark = await _library.openDiagram(widget.bookId);
    if (mark == null || !mounted) return;
    final diagrams = await ref.read(bookDiagramsProvider(widget.bookId).future);
    final diagram = diagrams.where((d) => pdfDiagramMark(d.page, d.index) == mark).firstOrNull;
    if (diagram != null && mounted) _openDiagramScreen(diagram);
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    _readingTime.dispose();
    if (_keepingScreenOn) unawaited(WakelockPlus.disable());
    if (_page != _savedPage) unawaited(_library.savePosition(widget.bookId, _page));
    super.dispose();
  }

  void _onPageChanged(int? pageNumber) {
    if (pageNumber == null || pageNumber - 1 == _page || !mounted) return;
    final page = pageNumber - 1;
    setState(() => _page = page);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () {
      _savedPage = page;
      unawaited(_library.savePosition(widget.bookId, page));
    });
  }

  /// Reads the text of every page of [document] and finds the moves in it.
  Future<void> _findMoves(PdfDocument document) async {
    try {
      _outline = await document.loadOutline();
    } catch (_) {
      // A PDF without contents.
    }
    final pages = <PdfPageChars>[];
    var characters = 0;
    for (final (i, page) in document.pages.indexed) {
      if (_disposed) return;
      try {
        final text = await page.loadStructuredText(ensureLoaded: true);
        characters += text.fullText.trim().length;
        pages.add((
          text: text.fullText,
          // y going up, as the PDF has it: a box's bottom is its top on the page.
          boxes: [for (final r in text.charRects) Rect.fromLTRB(r.left, r.bottom, r.right, r.top)],
        ));
      } catch (_) {
        pages.add((text: '', boxes: const []));
      }
      if (mounted && i % 10 == 0) setState(() => _finding = i / document.pages.length);
    }
    final text = await compute(annotatePdfText, pages);
    if (!mounted) return;
    setState(() {
      _text = text;
      _pageTexts = pages;
      _pageSizes = [for (final page in document.pages) Size(page.width, page.height)];
      _movesByPage = {};
      for (final (move, box) in text.boxes.indexed) {
        if (box != null) (_movesByPage[box.page] ??= []).add(move);
      }
    });
    // A scanned book: pictures of its pages, with no text to find moves in.
    if (characters < document.pages.length * 20) {
      showSnackBar(context, "This PDF has no text (a scanned book): its moves can't be tapped.");
    }
    unawaited(_findDiagrams(document));
  }

  /// Searches the pages not yet searched for diagrams, from the page on screen.
  Future<void> _findDiagrams(PdfDocument document) async {
    await ref
        .read(pdfDiagramFinderProvider)
        .find(
          widget.bookId,
          document,
          fromPage: _page,
          pageTexts: _pageTexts,
          stop: () => _disposed,
          onPage: (done, total) {
            if (mounted) setState(() => _findingDiagrams = (done: done, total: total));
          },
        );
    if (mounted) setState(() => _findingDiagrams = null);
  }

  /// Shows the diagram [diagram] on a board: as the move it follows, on the board above the text,
  /// when it shows that move's position; else opened on a screen of its own.
  void _showDiagram(PdfDiagram diagram) {
    final text = _text;
    final move = text == null
        ? null
        : diagramMoveOf(text, diagram, [for (final size in _pageSizes) size.height]);
    if (move != null) {
      _showMove(move);
      return;
    }
    _openDiagramScreen(diagram);
  }

  /// Opens [diagram] on a screen of its own.
  void _openDiagramScreen(PdfDiagram diagram) {
    setState(() {
      _move = null;
      _diagram = (page: diagram.page, index: diagram.index);
    });
    final title = ref
        .read(libraryProvider)
        .value
        ?.where((b) => b.id == widget.bookId)
        .firstOrNull
        ?.title;
    Navigator.of(context).push(
      PdfDiagramScreen.buildRoute(
        bookId: widget.bookId,
        bookTitle: title ?? 'Book',
        diagram: diagram,
        readingTime: _readingTime,
        // The diagram shown, outlined and brought on screen on the page behind.
        onShown: (shown) {
          if (!mounted) return;
          setState(() => _diagram = (page: shown.page, index: shown.index));
          _scrollToDiagram(shown);
        },
      ),
    );
  }

  /// Shows the move [index] on the board; [scroll] brings it on screen.
  void _showMove(int index, {bool scroll = false}) {
    setState(() {
      _move = index;
      _diagram = null;
    });
    if (!scroll || !_controller.isReady) return;
    if (_text?.boxes[index] case final box?) {
      unawaited(
        _controller.goToRectInsidePage(
          pageNumber: box.page + 1,
          rect: PdfRect(box.box.left, box.box.bottom, box.box.right, box.box.top),
          anchor: PdfPageAnchor.center,
        ),
      );
    }
  }

  /// Shows [diagram] on the board and brings it on screen.
  void _goToDiagram(PdfDiagram diagram) {
    _scrollToDiagram(diagram);
    _showDiagram(diagram);
  }

  /// Brings [diagram] on screen.
  void _scrollToDiagram(PdfDiagram diagram) {
    if (!_controller.isReady || diagram.page >= _pageSizes.length) return;
    final size = _pageSizes[diagram.page];
    unawaited(
      _controller.goToRectInsidePage(
        pageNumber: diagram.page + 1,
        // y goes up in the PDF.
        rect: PdfRect(
          diagram.box.left * size.width,
          (1 - diagram.box.top) * size.height,
          diagram.box.right * size.width,
          (1 - diagram.box.bottom) * size.height,
        ),
        anchor: PdfPageAnchor.center,
      ),
    );
  }

  void _goToPage(int page) {
    if (_controller.isReady) unawaited(_controller.goToPage(pageNumber: page + 1));
  }

  Future<void> _askPage(int pageCount) async {
    final input = TextEditingController(text: '${_page + 1}');
    final page = await showAdaptiveDialog<int>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: const Text('Go to page'),
        content: Material(
          type: MaterialType.transparency,
          child: TextField(
            key: const ValueKey('pdf-page-input'),
            controller: input,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(helperText: '1 to $pageCount'),
            onSubmitted: (value) => Navigator.of(context).pop(int.tryParse(value)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(int.tryParse(input.text)),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    // Not disposed: the dialog's field is still drawn while it closes, after this returns.
    if (page != null) _goToPage((page - 1).clamp(0, pageCount - 1));
  }

  /// Writes or changes the note on the move [move] of [text].
  Future<void> _editNote(PdfBookText text, int move) async {
    final label = moveLabel(text.text.moves[move].line);
    final notes = ref.read(bookNotesProvider(widget.bookId)).value;
    final note = await showBookNoteDialog(context, label: label, initial: notes?[move]?.note);
    if (note == null) return;
    await _library.saveNote(
      widget.bookId,
      move: move,
      label: label,
      place: text.boxes[move]?.page ?? text.blockPages[text.text.moves[move].block],
      note: note,
    );
  }

  /// The PDF's contents as a flat list, each entry with its depth.
  List<({String title, int? page, int depth})> _contentsEntries() {
    final entries = <({String title, int? page, int depth})>[];
    void addEntries(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        entries.add((title: node.title, page: node.dest?.pageNumber, depth: depth));
        addEntries(node.children, depth + 1);
      }
    }

    addEntries(_outline, 0);
    return entries;
  }

  Future<void> _showContents() {
    final pageCount = _controller.isReady ? _controller.pageCount : 0;
    final bookmarks = ref.read(bookBookmarksProvider(widget.bookId)).value ?? const IListConst([]);
    final notes = ref.read(bookNotesProvider(widget.bookId)).value?.values ?? const <BookNote>[];
    final diagrams =
        ref.read(bookDiagramsProvider(widget.bookId)).value ?? const IListConst<PdfDiagram>([]);
    final figurines = ref.read(bookReaderSettingsProvider).figurines;
    final text = _text;
    final entries = _contentsEntries();
    // You are here: the last entry starting at or before the page on screen.
    final here = entries.lastIndexWhere((e) => e.page != null && e.page! - 1 <= _page);
    return showAdaptiveBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
      builder: (context) => BookContentsSheet(
        header: [
          ListTile(
            key: const ValueKey('pdf-go-to-page'),
            leading: const Icon(Icons.numbers),
            title: const Text('Go to page'),
            subtitle: Text('Page ${_page + 1} of $pageCount'),
            onTap: () {
              Navigator.of(context).pop();
              unawaited(_askPage(pageCount));
            },
          ),
          ListTile(
            key: const ValueKey('pdf-pages'),
            leading: const Icon(Icons.grid_view),
            title: const Text('Pages'),
            subtitle: const Text('The pages around this one, with their diagrams'),
            enabled: _controller.isReady,
            onTap: () async {
              Navigator.of(context).pop();
              final page = await Navigator.of(this.context).push(
                PdfPagesScreen.buildRoute(
                  document: _controller.document,
                  current: _page,
                  diagrams: diagrams,
                ),
              );
              if (page != null) _goToPage(page);
            },
          ),
          ListTile(
            key: const ValueKey('pdf-all-diagrams'),
            leading: const Icon(Icons.apps),
            title: const Text('All diagrams'),
            subtitle: Text(
              [
                '${diagrams.length} found',
                if (diagrams.where((d) => !d.sure).length case final n when n > 0) '$n to check',
              ].join(' · '),
            ),
            onTap: () async {
              Navigator.of(context).pop();
              final diagram = await Navigator.of(this.context)
                  .push(PdfDiagramsScreen.buildRoute(bookId: widget.bookId));
              if (diagram != null) _goToDiagram(diagram);
            },
          ),
        ],
        contents: [
          for (final (i, entry) in entries.indexed)
            ListTile(
              contentPadding: EdgeInsetsDirectional.only(start: 16.0 + 16 * entry.depth, end: 16),
              title: Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: i == here ? const Text('You are here') : null,
              selected: i == here,
              trailing: entry.page == null ? null : Text('p ${entry.page}'),
              onTap: entry.page == null
                  ? null
                  : () {
                      Navigator.of(context).pop();
                      _goToPage(entry.page! - 1);
                    },
            ),
        ],
        bookmarks: [
          for (final page in bookmarks)
            ListTile(
              leading: const Icon(Icons.star),
              title: Text('Page ${page + 1}'),
              onTap: () {
                Navigator.of(context).pop();
                _goToPage(page);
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
              trailing: Text('p ${note.place + 1}'),
              onTap: () {
                Navigator.of(context).pop();
                if (text != null && note.move < text.text.moves.length) {
                  _showMove(note.move, scroll: true);
                } else {
                  _goToPage(note.place);
                }
              },
            ),
        ],
      ),
    );
  }

  /// Searches the PDF's text or its moves.
  Future<void> _search() async {
    final text = _text;
    final pages = _pageTexts;
    if (text == null || pages == null) return;
    final hit = await showBookSearch(
      context,
      places: [
        for (final (i, page) in pages.indexed)
          if (page.text.trim().isNotEmpty) (place: i, text: page.text),
      ].toIList(),
      moves: [
        for (final (i, move) in text.text.moves.indexed)
          (move: i, san: move.line.last, place: text.boxes[i]?.page ?? text.blockPages[move.block]),
      ].toIList(),
      placeLabel: (page) => 'p ${page + 1}',
    );
    if (hit == null || !mounted) return;
    if (hit.move case final move?) {
      _showMove(move, scroll: true);
    } else {
      _goToPage(hit.place);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = ref.watch(bookBookmarksProvider(widget.bookId)).value;
    final figurines = ref.watch(bookReaderSettingsProvider.select((s) => s.figurines));
    final title = ref
        .watch(libraryProvider)
        .value
        ?.where((b) => b.id == widget.bookId)
        .firstOrNull
        ?.title;
    final scheme = ColorScheme.of(context);
    final bookmarked = bookmarks?.contains(_page) ?? false;
    final pageCount = _controller.isReady ? _controller.pageCount : 0;
    final text = _text;
    final notes = ref.watch(bookNotesProvider(widget.bookId)).value ?? const IMapConst({});
    final diagrams =
        ref.watch(bookDiagramsProvider(widget.bookId)).value ?? const IListConst<PdfDiagram>([]);
    final diagramsByPage = <int, List<PdfDiagram>>{};
    for (final diagram in diagrams) {
      (diagramsByPage[diagram.page] ??= []).add(diagram);
    }
    // The diagram last opened, outlined on the page.
    final diagramIndex = _diagram == null
        ? -1
        : diagrams.indexWhere((d) => d.page == _diagram!.page && d.index == _diagram!.index);
    final diagram = diagramIndex < 0 ? null : diagrams[diagramIndex];
    final pageDiagrams = (diagramsByPage[_page] ?? const <PdfDiagram>[]).toIList();
    // The diagram marked as the last one, and the one the footer's dot marks: the diagram opened
    // if it's on the page, else the page's first.
    final lastDiagram = ref.watch(bookLastDiagramProvider(widget.bookId)).value;
    final toMark = diagram != null && diagram.page == _page ? diagram : pageDiagrams.firstOrNull;
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(title ?? 'Book', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          SemanticIconButton(
            key: const ValueKey('book-search'),
            icon: const Icon(Icons.search),
            semanticsLabel: 'Search the book',
            onPressed: _text == null ? null : () => unawaited(_search()),
          ),
          SemanticIconButton(
            key: const ValueKey('book-settings'),
            icon: const Icon(Icons.text_fields),
            semanticsLabel: 'Reader settings',
            onPressed: () => unawaited(showBookReaderSettings(context, pdf: true)),
          ),
          SemanticIconButton(
            key: const ValueKey('book-contents'),
            icon: const Icon(Icons.toc),
            semanticsLabel: 'Contents, pages and diagrams',
            onPressed: () => unawaited(_showContents()),
          ),
        ],
      ),
      body: Column(
        children: [
          if (text == null)
            LinearProgressIndicator(value: _finding, minHeight: 2)
          else if (_findingDiagrams case (:final done, :final total))
            LinearProgressIndicator(
              key: const ValueKey('pdf-finding-diagrams'),
              value: total == 0 ? null : done / total,
              minHeight: 2,
            ),
          if ((_move, text) case (final move?, final text?))
            BookBoardPanel(
              bookId: widget.bookId,
              line: text.text.moves[move].line,
              bookTitle: title ?? 'Book',
              place: [
                if (text.boxes[move] case (:final page, box: _)) 'p. ${page + 1}',
                moveLabel(text.text.moves[move].line),
              ].join(', '),
              orientation: _orientation,
              figurines: figurines,
              onClose: () => setState(() => _move = null),
              onFlip: () => setState(() => _orientation = _orientation.opposite),
              onPrevious: move > 0 ? () => _showMove(move - 1, scroll: true) : null,
              onNext: move < text.text.moves.length - 1
                  ? () => _showMove(move + 1, scroll: true)
                  : null,
              nextMove: nextBookMove(text.text, move),
              bookLine: bookLineAfter(text.text, move),
              details: BookMoveNote(
                note: notes[move]?.note,
                onEdit: () => unawaited(_editNote(text, move)),
              ),
            ),
          Expanded(
            child: PdfViewer.file(
              _library.fileOf(widget.bookId, format: 'pdf').path,
              key: const ValueKey('pdf-viewer'),
              controller: _controller,
              initialPageNumber: widget.page + 1,
              params: PdfViewerParams(
                backgroundColor: scheme.surfaceContainer,
                onViewerReady: (document, _) => unawaited(_findMoves(document)),
                onPageChanged: _onPageChanged,
                pageOverlaysBuilder: (context, pageRect, page) => [
                  for (final d in diagramsByPage[page.pageNumber - 1] ?? const <PdfDiagram>[])
                    Positioned.fromRect(
                      rect: Rect.fromLTRB(
                        d.box.left * pageRect.width,
                        d.box.top * pageRect.height,
                        d.box.right * pageRect.width,
                        d.box.bottom * pageRect.height,
                      ),
                      child: PdfOverlayInteractionRegion(
                        key: ValueKey('book-diagram-${d.page}-${d.index}'),
                        onTap: (_) {
                          _showDiagram(d);
                          return true;
                        },
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: diagram == d
                                        ? scheme.primary
                                        : scheme.primary.withValues(alpha: 0.5),
                                    width: diagram == d ? 3 : 1.5,
                                  ),
                                ),
                              ),
                            ),
                            if (lastDiagram == pdfDiagramMark(d.page, d.index))
                              const Positioned(top: -7, left: -7, child: LastDiagramDot()),
                            if (!d.sure)
                              Positioned(
                                top: -9,
                                right: -9,
                                child: CircleAvatar(
                                  radius: 9,
                                  backgroundColor: scheme.primary,
                                  child: Text(
                                    '?',
                                    style: TextStyle(
                                      color: scheme.onPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  for (final move in _movesByPage[page.pageNumber - 1] ?? const <int>[])
                    if (text?.boxes[move] case final box?)
                      Builder(
                        builder: (context) {
                          final rect = PdfRect(
                            box.box.left,
                            box.box.bottom,
                            box.box.right,
                            box.box.top,
                          ).toRect(page: page, scaledPageSize: pageRect.size).inflate(2);
                          return Positioned.fromRect(
                            rect: rect,
                            child: PdfOverlayInteractionRegion(
                              key: ValueKey('book-move-$move'),
                              onTap: (_) {
                                _showMove(move);
                                return true;
                              },
                              onLongPress: (_) {
                                if (text != null) unawaited(_editNote(text, move));
                                return true;
                              },
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: move == _move
                                      ? scheme.primary.withValues(alpha: 0.3)
                                      : scheme.primary.withValues(alpha: 0.06),
                                  // A move with a note: underlined thicker, in another colour.
                                  border: Border(
                                    bottom: notes.containsKey(move)
                                        ? BorderSide(color: scheme.tertiary, width: 3)
                                        : BorderSide(color: scheme.primary, width: 1.5),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                ],
              ),
            ),
          ),
          BookReaderFooter(
            text: [
              if (pageCount > 0) 'p ${_page + 1} of $pageCount' else 'p ${_page + 1}',
              if (pageDiagrams.isNotEmpty)
                '${pageDiagrams.length} ${pageDiagrams.length == 1 ? 'diagram' : 'diagrams'}',
              if (pageDiagrams.where((d) => !d.sure).length case final toCheck when toCheck > 0)
                '$toCheck to check',
            ].join(' · '),
            bookmarked: bookmarked,
            onBookmark: () => unawaited(_library.toggleBookmark(widget.bookId, _page)),
            // Reading counts as study time, as a study does.
            clock: SessionClock(
              category: Discipline.strategy,
              limit: kMaxStopwatchDuration,
              time: _readingTime,
            ),
            lastDiagram: LastDiagramButton(
              marked: toMark != null && lastDiagram == pdfDiagramMark(toMark.page, toMark.index),
              onPressed: toMark == null
                  ? null
                  : () => unawaited(
                      _library.toggleLastDiagram(
                        widget.bookId,
                        pdfDiagramMark(toMark.page, toMark.index),
                      ),
                    ),
            ),
            action: pageDiagrams.isEmpty
                ? null
                : TextButton(
                    key: const ValueKey('pdf-make-puzzles'),
                    onPressed: () => unawaited(
                      showMakePuzzles(
                        context,
                        bookId: widget.bookId,
                        bookTitle: title ?? 'Book',
                        page: _page,
                        diagrams: pageDiagrams,
                      ),
                    ),
                    child: const Text('Make puzzles'),
                  ),
          ),
        ],
      ),
    );
  }
}
