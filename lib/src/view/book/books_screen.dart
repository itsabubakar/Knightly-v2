import 'dart:async';
import 'dart:typed_data';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/book/book_import_screen.dart';
import 'package:lichess_mobile/src/view/book/book_reader_screen.dart';
import 'package:lichess_mobile/src/view/book/pdf_book_screens.dart';
import 'package:lichess_mobile/src/view/book/pdf_reader_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_action_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// Opens a book shared into the app or opened with it (an EPUB or a PDF named [fileName]): the
/// book already in the library with that title, else the book added to it.
Future<void> openSharedBook(BuildContext context, String fileName, Uint8List bytes) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final library = container.read(bookLibraryProvider);
  final format = fileName.toLowerCase().endsWith('.pdf') ? 'pdf' : 'epub';
  final title = fileName.replaceAll(RegExp(r'\.(epub|pdf)$', caseSensitive: false), '');
  try {
    final books = await container.read(libraryProvider.future);
    final LibraryBook book =
        books.where((b) => b.format == format && b.title == title).firstOrNull ??
        await library.add(fileName, bytes);
    if (!context.mounted) return;
    await Navigator.of(context).pushHidingTabBar(
      book.format == 'pdf'
          ? PdfReaderScreen.buildRoute(bookId: book.id, page: book.position)
          : BookReaderScreen.buildRoute(bookId: book.id, position: book.position),
    );
  } on EpubException catch (e) {
    if (context.mounted) showSnackBar(context, e.message, type: .error);
  } on BookException catch (e) {
    if (context.mounted) showSnackBar(context, e.message, type: .error);
  } catch (_) {
    if (context.mounted) showSnackBar(context, "Knightly couldn't read this book.", type: .error);
  }
}

/// [book]'s format and where the reader is in it: "PDF · page 46 of 260 · 18 %".
String bookProgressLine(LibraryBook book) {
  final percent = book.blocks == 0 ? 0 : book.position * 100 ~/ book.blocks;
  return [
    if (book.format == 'pdf') 'PDF' else 'EPUB',
    if (book.openedAt == null)
      'not started'
    else ...[
      if (book.format == 'pdf') 'page ${book.position + 1} of ${book.blocks}',
      '$percent %',
    ],
  ].join(' · ');
}

/// Opens [book] in its reader, where it was left.
Future<void> openLibraryBook(BuildContext context, LibraryBook book, {int? page}) =>
    Navigator.of(context).pushHidingTabBar(
      book.format == 'pdf'
          ? PdfReaderScreen.buildRoute(bookId: book.id, page: page ?? book.position)
          : BookReaderScreen.buildRoute(bookId: book.id, position: book.position),
    );

/// The books read in Knightly: DRM-free EPUBs and PDFs added from the phone's files, each opened in
/// its reader where it was left.
class const BooksScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute() => buildScreenRoute(screen: const BooksScreen());

  @override
  ConsumerState<BooksScreen> createState() => _BooksScreenState();
}

class _BooksScreenState() extends ConsumerState<BooksScreen> {
  /// Whether a book being added is read.
  bool _adding = false;

  Future<void> _add() async {
    final file = await FilePicker.pickFile(type: .custom, allowedExtensions: ['epub', 'pdf']);
    if (file == null || !mounted) return;
    setState(() => _adding = true);
    try {
      final bytes = Uint8List.fromList(
        await file.readAsByteStream().fold<List<int>>([], (all, chunk) => all..addAll(chunk)),
      );
      final book = await ref.read(bookLibraryProvider).add(file.name, bytes);
      if (!mounted) return;
      _open(book);
    } on EpubException catch (e) {
      if (mounted) showSnackBar(context, e.message, type: .error);
    } on BookException catch (e) {
      if (mounted) showSnackBar(context, e.message, type: .error);
    } catch (_) {
      if (mounted) showSnackBar(context, "Knightly couldn't read this book.", type: .error);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _open(LibraryBook book, {int? page}) => openLibraryBook(context, book, page: page);

  Future<void> _rename(LibraryBook book) async {
    final input = TextEditingController(text: book.title);
    final title = await showAdaptiveDialog<String>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: const Text('Rename'),
        content: Material(
          type: MaterialType.transparency,
          child: TextField(
            key: const ValueKey('book-rename-input'),
            controller: input,
            autofocus: true,
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(
            key: const ValueKey('book-rename-save'),
            onPressed: () => Navigator.of(context).pop(input.text),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    // Not disposed: the dialog's field is still drawn while it closes, after this returns.
    if (title != null) await ref.read(bookLibraryProvider).rename(book.id, title);
  }

  Future<void> _menu(LibraryBook book) => showAdaptiveActionSheet<void>(
    context: context,
    title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    actions: [
      if (book.format == 'pdf')
        BottomSheetAction(
          makeLabel: (context) => Text(
            [
              'All diagrams',
              if (book.diagrams > 0) '${book.diagrams}',
              if (book.toCheck > 0) '${book.toCheck} to check',
            ].join(' · '),
          ),
          onPressed: () async {
            final diagram = await Navigator.of(context)
                .push(PdfDiagramsScreen.buildRoute(bookId: book.id));
            if (diagram != null && mounted) _open(book, page: diagram.page);
          },
        ),
      // The book-to-study import reads EPUBs only.
      if (book.format == 'epub')
        BottomSheetAction(
          makeLabel: (context) => const Text('Make a study from this book'),
          onPressed: () async {
            final bytes = await ref
                .read(bookLibraryProvider)
                .fileOf(book.id, format: 'epub')
                .readAsBytes();
            if (!mounted) return;
            Navigator.of(
              context,
            ).push(BookImportScreen.buildRoute(book: (name: '${book.title}.epub', bytes: bytes)));
          },
        ),
      BottomSheetAction(
        makeLabel: (context) => const Text('Rename'),
        onPressed: () => unawaited(_rename(book)),
      ),
      BottomSheetAction(
        makeLabel: (context) => const Text('Delete book'),
        onPressed: () async {
          final confirmed = await showAdaptiveDialog<bool>(
            context: context,
            builder: (context) => AlertDialog.adaptive(
              title: Text('Delete ${book.title}?'),
              content: const Text(
                'The book, where you are in it, its bookmarks and notes are deleted. Puzzles made '
                'from it are kept.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Delete'),
                ),
              ],
            ),
          );
          if (confirmed == true) await ref.read(bookLibraryProvider).remove(book.id);
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final books = ref.watch(libraryProvider);
    final puzzles = {
      for (final source
          in ref.watch(bookPuzzleSourcesProvider).value ?? const IListConst<BookPuzzleSource>([]))
        source.bookId: source.puzzles,
    };
    final scheme = ColorScheme.of(context);
    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: const Text('Books'),
        actions: [
          SemanticIconButton(
            key: const ValueKey('books-add'),
            icon: const Icon(Icons.add),
            semanticsLabel: 'Add a book',
            onPressed: _adding ? null : () => unawaited(_add()),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_adding) const LinearProgressIndicator(),
          Expanded(
            child: switch (books) {
              AsyncData(value: final list) when list.isEmpty => Center(
                child: Padding(
                  padding: Styles.bodyPadding,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No books yet', style: Styles.title),
                      const SizedBox(height: 8),
                      const Text(
                        'Add a chess book you own, EPUB or PDF. Scanned PDFs work too. Its '
                        'diagrams open on a board and its exercises become puzzles.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _adding ? null : () => unawaited(_add()),
                        child: const Text('Add a book'),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Or, in your files app, open a book with Knightly.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              AsyncData(value: final list) => ListView.separated(
                padding: Styles.verticalBodyPadding,
                // The book read last, to continue, then all the books.
                itemCount: list.length + 1,
                separatorBuilder: (_, index) => index == 0
                    ? const SizedBox.shrink()
                    : const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final last = list.first;
                    final cover = ref.read(bookLibraryProvider).coverOf(last.id);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (last.openedAt != null)
                          Card(
                            key: const ValueKey('books-continue'),
                            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 56,
                                    height: 78,
                                    child: cover.existsSync()
                                        ? Image.file(cover, fit: BoxFit.cover)
                                        : ColoredBox(color: scheme.onSurface),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          last.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: Styles.bold,
                                        ),
                                        Text(
                                          bookProgressLine(last),
                                          style: TextStyle(color: scheme.onSurfaceVariant),
                                        ),
                                        const SizedBox(height: 6),
                                        FilledButton(
                                          onPressed: () => _open(last),
                                          child: const Text('Continue reading'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          child: Text('All books · ${list.length}', style: Styles.sectionTitle),
                        ),
                      ],
                    );
                  }
                  final book = list[index - 1];
                  final cover = ref.read(bookLibraryProvider).coverOf(book.id);
                  final made = puzzles[book.id] ?? 0;
                  return ListTile(
                    key: ValueKey('book-${book.id}'),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading: SizedBox(
                      width: 40,
                      height: 56,
                      child: cover.existsSync()
                          ? Image.file(cover, fit: BoxFit.cover)
                          : ColoredBox(
                              color: scheme.onSurface,
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Text(
                                  book.title,
                                  maxLines: 4,
                                  overflow: TextOverflow.clip,
                                  style: TextStyle(
                                    color: scheme.surface,
                                    fontFamily: Mono.serif,
                                    fontSize: 7,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    title: Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        [
                          if (book.author.isNotEmpty) book.author,
                          bookProgressLine(book),
                        ].join(' · '),
                        if (book.diagrams > 0 || made > 0)
                          [
                            if (book.diagrams > 0) '${book.diagrams} diagrams',
                            if (made > 0) '$made made into puzzles',
                            if (book.toCheck > 0) '${book.toCheck} to check',
                          ].join(' · '),
                      ].join('\n'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: SemanticIconButton(
                      icon: const Icon(Icons.more_vert),
                      semanticsLabel: 'More',
                      onPressed: () => unawaited(_menu(book)),
                    ),
                    onTap: () => _open(book),
                  );
                },
              ),
              AsyncError() => const Center(child: Text("Couldn't load your books.")),
              _ => const Center(child: CircularProgressIndicator.adaptive()),
            },
          ),
        ],
      ),
    );
  }
}
