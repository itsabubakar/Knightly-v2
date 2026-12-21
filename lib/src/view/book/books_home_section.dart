import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/view/book/books_screen.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// Home's books: the ones read last, each where the reader is in it, to continue; the header opens
/// them all. Without books, says how to add one.
class const BooksHomeSection({final int maxItems = 3, super.key}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final books = ref.watch(libraryProvider).value;
    if (books == null) return const SizedBox.shrink();
    final scheme = ColorScheme.of(context);
    void openAll() => Navigator.of(context).push(BooksScreen.buildRoute());
    if (books.isEmpty) {
      return Padding(
        padding: Styles.bodySectionPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListSectionHeader(title: Text('Books')),
            const SizedBox(height: 4.0),
            Text(
              'No books yet. Add a chess book you own, EPUB or PDF: its diagrams open on a board '
              'and its exercises become puzzles.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('home-books-add'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: openAll,
                child: const Text('Add a book →'),
              ),
            ),
          ],
        ),
      );
    }
    final library = ref.read(bookLibraryProvider);
    return ListSection(
      margin: Styles.bodySectionPadding,
      header: const Text('Books'),
      onHeaderTap: openAll,
      hasLeading: true,
      children: [
        for (final book in books.take(maxItems))
          ListTile(
            key: ValueKey('home-book-${book.id}'),
            leading: SizedBox(
              width: 30,
              height: 42,
              child: library.coverOf(book.id).existsSync()
                  ? Image.file(library.coverOf(book.id), fit: BoxFit.cover)
                  : Icon(Icons.menu_book_outlined, color: scheme.primary),
            ),
            title: Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(bookProgressLine(book)),
                if (book.openedAt != null && book.blocks > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6.0),
                    child: SizedBox(
                      width: 120,
                      child: LinearProgressIndicator(
                        value: (book.position + 1) / book.blocks,
                        minHeight: 2,
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                  ),
              ],
            ),
            onTap: () => openLibraryBook(context, book),
          ),
      ],
    );
  }
}
