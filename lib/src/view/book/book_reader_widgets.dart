import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/book/book_search.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:material_ui/material_ui.dart';

/// The colours of the reader's page: its background and its text.
({Color background, Color text}) bookPageColors(BookPage page) => switch (page) {
  BookPage.light => (background: const Color(0xFFFFFFFF), text: const Color(0xFF1C1C1C)),
  BookPage.sepia => (background: const Color(0xFFF4ECD8), text: const Color(0xFF4A3B2A)),
  BookPage.dark => (background: const Color(0xFF151515), text: const Color(0xFFDDDDDD)),
};

/// The reader's settings, over the page so that a change shows as it's made: the text's size and
/// page colour (an EPUB's: a PDF is shown as printed), how moves are written, the screen kept on.
Future<void> showBookReaderSettings(BuildContext context, {required bool pdf}) =>
    showAdaptiveBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final settings = ref.watch(bookReaderSettingsProvider);
          final notifier = ref.read(bookReaderSettingsProvider.notifier);
          return BottomSheetScrollableContainer(
            children: [
              if (!pdf) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Text size', style: Styles.sectionTitle),
                ),
                Row(
                  children: [
                    const SizedBox(width: 16),
                    const Text('A', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: Slider.adaptive(
                        key: const ValueKey('book-text-size'),
                        value: settings.textScale,
                        min: BookReaderSettingsNotifier.minScale,
                        max: BookReaderSettingsNotifier.maxScale,
                        divisions: 8,
                        onChanged: (value) => unawaited(notifier.setTextScale(value)),
                      ),
                    ),
                    const Text('A', style: TextStyle(fontSize: 22)),
                    const SizedBox(width: 16),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Text('Page', style: Styles.sectionTitle),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SegmentedButton<BookPage>(
                    key: const ValueKey('book-page-colour'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: BookPage.light, label: Text('Light')),
                      ButtonSegment(value: BookPage.sepia, label: Text('Sepia')),
                      ButtonSegment(value: BookPage.dark, label: Text('Dark')),
                    ],
                    selected: {settings.page},
                    onSelectionChanged: (pages) => unawaited(notifier.setPage(pages.first)),
                  ),
                ),
              ],
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text('Moves', style: Styles.sectionTitle),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<bool>(
                  key: const ValueKey('book-moves-written'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('♘f3 figurines')),
                    ButtonSegment(value: false, label: Text('Nf3 letters')),
                  ],
                  selected: {settings.figurines},
                  onSelectionChanged: (values) => unawaited(notifier.setFigurines(values.first)),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                key: const ValueKey('book-keep-screen-on'),
                title: const Text('Keep the screen on'),
                subtitle: const Text('While a book is open'),
                value: settings.keepScreenOn,
                onChanged: (value) => unawaited(notifier.setKeepScreenOn(value)),
              ),
            ],
          );
        },
      ),
    );

/// Searches a book: its text ([places]) or its moves ([moves], however they're printed). Gives the
/// result tapped.
Future<BookSearchHit?> showBookSearch(
  BuildContext context, {
  required IList<BookSearchPlace> places,
  required IList<BookSearchMove> moves,

  /// Where a place is, to show with a result ("Ch 4 · Byrne – Fischer", "p 112").
  required String Function(int place) placeLabel,
}) => showAdaptiveBottomSheet<BookSearchHit>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
  builder: (context) => BookSearchSheet(places: places, moves: moves, placeLabel: placeLabel),
);

/// The search of a book: a query, searched in the text or the moves, and what was found.
class const BookSearchSheet({
  required final IList<BookSearchPlace> places,
  required final IList<BookSearchMove> moves,
  required final String Function(int place) placeLabel,
  super.key,
}) extends StatefulWidget {
  @override
  State<BookSearchSheet> createState() => _BookSearchSheetState();
}

class _BookSearchSheetState() extends State<BookSearchSheet> {
  final _query = TextEditingController();
  bool _moves = false;
  IList<BookSearchHit> _hits = const IListConst([]);

  /// The text of each place, to show a move's result in its sentence.
  late final Map<int, String> _texts = {for (final place in widget.places) place.place: place.text};

  void _search() {
    final query = _query.text;
    setState(() {
      _hits = _moves
          ? searchBookMoves(widget.moves, query, (place) => _texts[place] ?? '')
          : searchBookText(widget.places, query);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final query = _query.text.trim();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const ValueKey('book-search-input'),
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: _moves ? 'A move: Be6, ♗e6, 17...Be6' : 'Words in the book',
              ),
              onChanged: (_) => _search(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                for (final moves in [false, true]) ...[
                  ChoiceChip(
                    key: ValueKey(moves ? 'book-search-moves' : 'book-search-text'),
                    label: Text(moves ? 'Move' : 'Text'),
                    selected: _moves == moves,
                    onSelected: (_) {
                      _moves = moves;
                      _search();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                const Spacer(),
                if (query.length >= 2)
                  Text(
                    _hits.length >= kMaxSearchHits
                        ? '$kMaxSearchHits+ places'
                        : '${_hits.length} ${_hits.length == 1 ? 'place' : 'places'}',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _hits.length,
              itemBuilder: (context, index) {
                final hit = _hits[index];
                return ListTile(
                  key: ValueKey('book-search-hit-$index'),
                  title: Text(widget.placeLabel(hit.place), style: Styles.bold),
                  subtitle: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: hit.snippet.substring(0, hit.start)),
                        TextSpan(
                          text: hit.snippet.substring(hit.start, hit.end),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            backgroundColor: scheme.primary.withValues(alpha: 0.2),
                          ),
                        ),
                        TextSpan(text: hit.snippet.substring(hit.end)),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(context).pop(hit),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// The reader's footer: where the reader is ([text]), an [action] (a PDF page's Make puzzles), the
/// time spent reading ([clock]) and the bookmark of this place.
class const BookReaderFooter({
  required final String text,
  required final bool bookmarked,
  required final VoidCallback onBookmark,
  final Widget? action,
  final Widget? clock,

  /// After the clock: marks a diagram as the last one (a [LastDiagramButton]).
  final Widget? lastDiagram,
  final Color? background,
  final Color? foreground,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Material(
      color: background ?? scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  text,
                  key: const ValueKey('book-footer'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: foreground ?? scheme.onSurfaceVariant),
                ),
              ),
              ?action,
              if (clock != null) Padding(padding: const EdgeInsets.only(left: 8), child: clock),
              ?lastDiagram,
              SemanticIconButton(
                key: const ValueKey('book-bookmark'),
                icon: Icon(
                  bookmarked ? Icons.star : Icons.star_border,
                  color: bookmarked ? scheme.primary : foreground,
                ),
                semanticsLabel: bookmarked ? 'Remove the bookmark' : 'Bookmark this page',
                onPressed: onBookmark,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Marks a diagram as the user's last in the book, or removes the mark: a dot, filled when the
/// diagram it marks is the marked one. Disabled ([onPressed] null) without a diagram to mark.
class const LastDiagramButton({
  required final bool marked,
  required final VoidCallback? onPressed,
  final Color? color,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SemanticIconButton(
      key: const ValueKey('book-last-diagram'),
      icon: Icon(
        marked ? Icons.circle : Icons.circle_outlined,
        size: 18,
        color: marked ? ColorScheme.of(context).primary : color,
      ),
      semanticsLabel: marked ? 'Remove the last diagram mark' : 'Mark as your last diagram',
      onPressed: onPressed,
    );
  }
}

/// The dot on the diagram marked as the user's last in the book: on the page, and in All diagrams.
class const LastDiagramDot({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Container(
      key: const ValueKey('book-last-diagram-dot'),
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.primary,
        border: Border.all(color: scheme.surface, width: 2),
      ),
    );
  }
}

/// The reader's contents, bookmarks and notes, a tab each, with their counts.
class const BookContentsSheet({
  /// Above the tabs: going to a page, the pages, all diagrams.
  final List<Widget> header = const [],
  required final List<Widget> contents,
  required final List<Widget> bookmarks,
  required final List<Widget> notes,

  /// Below the contents: making a study from the book.
  final List<Widget> footer = const [],
  super.key,
}) extends StatefulWidget {
  @override
  State<BookContentsSheet> createState() => _BookContentsSheetState();
}

class _BookContentsSheetState() extends State<BookContentsSheet> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final shown = switch (_tab) {
      0 => [...widget.contents, ...widget.footer],
      1 => widget.bookmarks,
      _ => widget.notes,
    };
    final empty = switch (_tab) {
      0 => 'This book has no contents.',
      1 => 'No bookmarks yet: ☆ at the bottom of the page bookmarks it.',
      _ => 'No notes yet: long-press a move in the text to write one.',
    };
    return BottomSheetScrollableContainer(
      children: [
        ...widget.header,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Wrap(
            spacing: 8,
            children: [
              for (final (i, label) in [
                'Contents',
                'Bookmarks ${widget.bookmarks.length}',
                'Notes ${widget.notes.length}',
              ].indexed)
                ChoiceChip(
                  key: ValueKey('book-contents-tab-$i'),
                  label: Text(label),
                  selected: _tab == i,
                  onSelected: (_) => setState(() => _tab = i),
                ),
            ],
          ),
        ),
        if (shown.isEmpty || (_tab == 0 && widget.contents.isEmpty))
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(empty, style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
        ...shown,
      ],
    );
  }
}

/// The label of a move in a list: with figurines when the reader shows them.
String bookMoveLabel(String label, {required bool figurines}) =>
    figurines ? withFigurines(label) : label;
