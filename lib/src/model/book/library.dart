import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show Rect;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/common/preloaded_data.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A book in the library: what the reader shows of it, and where the reader is in it.
typedef LibraryBook = ({
  String id,
  String title,
  String author,

  /// The book's file format: "epub" or "pdf".
  String format,
  DateTime addedAt,

  /// When the book was last opened, null if never.
  DateTime? openedAt,

  /// Where the reader was: the block of its text for an EPUB, the page (from 0) for a PDF.
  int position,

  /// How many blocks of text and pictures it has (an EPUB) or pages (a PDF), for the progress.
  int blocks,

  /// How many of its pictures show a position the reader knows (diagrams after a move).
  int diagrams,

  /// How many of its diagrams (a PDF's) have a square to check: read without being sure of it.
  int toCheck,
});

/// A book Knightly can't add, with the reason, to show.
class const BookException(final String message) implements Exception {
  @override
  String toString() => message;
}

/// A book opened for reading: its text and pictures, and the chess in its text.
typedef OpenedBook = ({ReaderBook book, BookText text});

/// Reads the EPUB [bytes] for the reader, and finds the chess in it (in a background isolate: a book
/// is big).
OpenedBook readBookForReading(Uint8List bytes) {
  final book = readEpubForReading(bytes);
  final text = annotateBookText([
    for (final block in book.blocks) (text: block.text, heading: block.heading),
  ]);
  return (book: book, text: text);
}

/// The diagrams of [opened] whose position the reader knows: the pictures just after a move.
int knownDiagrams(OpenedBook opened) => [
  for (final (i, block) in opened.book.blocks.indexed)
    if (block.image != null && diagramMove(opened.text, i) != null) i,
].length;

/// The books in the library, the last opened first.
final libraryProvider = FutureProvider.autoDispose<IList<LibraryBook>>((Ref ref) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.rawQuery(
    'SELECT book.*, (SELECT COUNT(*) FROM book_diagram d WHERE d.bookId = book.id AND d.sure = 0) '
    'AS toCheck FROM book ORDER BY COALESCE(openedAt, addedAt) DESC',
  );
  return [for (final row in rows) _bookOf(row)].toIList();
}, name: 'LibraryProvider');

/// The book [id] opened for reading.
final openedBookProvider = FutureProvider.autoDispose.family<OpenedBook, String>((
  Ref ref,
  String id,
) async {
  final bytes = await ref.read(bookLibraryProvider).fileOf(id, format: 'epub').readAsBytes();
  return await compute(readBookForReading, bytes);
}, name: 'OpenedBookProvider');

/// The bookmarks of the book [id]: the blocks marked, in reading order.
final bookBookmarksProvider = FutureProvider.autoDispose.family<IList<int>, String>((
  Ref ref,
  String id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'book_bookmark',
    columns: ['block'],
    where: 'bookId = ?',
    whereArgs: [id],
    orderBy: 'block',
  );
  return [for (final row in rows) row['block']! as int].toIList();
}, name: 'BookBookmarksProvider');

/// The diagram the user marked as their last in the book [id] (one per book), null when none: in a
/// PDF book "page:index" (0-based, see [pdfDiagramMark]), in an EPUB book its block.
final bookLastDiagramProvider = FutureProvider.autoDispose.family<String?, String>((
  Ref ref,
  String id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query('kv', where: 'key = ?', whereArgs: [_lastDiagramKey(id)]);
  return rows.firstOrNull?['value'] as String?;
}, name: 'BookLastDiagramProvider');

String _lastDiagramKey(String bookId) => 'bookLastDiagram:$bookId';

String _openDiagramKey(String bookId) => 'bookOpenDiagram:$bookId';

/// The mark of the diagram [index] of the page [page] of a PDF book, for
/// [BookLibrary.toggleLastDiagram].
String pdfDiagramMark(int page, int index) => '$page:$index';

/// The diagrams found so far in the PDF book [id], in page order.
final bookDiagramsProvider = FutureProvider.autoDispose.family<IList<PdfDiagram>, String>((
  Ref ref,
  String id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query(
    'book_diagram',
    where: 'bookId = ?',
    whereArgs: [id],
    orderBy: 'page, idx',
  );
  return [
    for (final row in rows)
      (
        page: row['page']! as int,
        index: row['idx']! as int,
        box: Rect.fromLTRB(
          row['x0']! as double,
          row['y0']! as double,
          row['x1']! as double,
          row['y1']! as double,
        ),
        placement: row['placement']! as String,
        orientation: row['orientation'] == 'black' ? Side.black : Side.white,
        toPlay: switch (row['toPlay']) {
          'white' => Side.white,
          'black' => Side.black,
          _ => null,
        },
        sure: row['sure'] == 1,
        unsure: (row['unsure']! as String).split(',').where((s) => s.isNotEmpty).toIList(),
      ),
  ].toIList();
}, name: 'BookDiagramsProvider');

/// A note written on a move of a book: the move's label ("17… Be6") and where it is (an EPUB's
/// block, a PDF's page), to list it.
typedef BookNote = ({int move, String label, int place, String note});

/// The notes on the moves of the book [id], by move, in reading order.
final bookNotesProvider = FutureProvider.autoDispose.family<IMap<int, BookNote>, String>((
  Ref ref,
  String id,
) async {
  final db = await ref.watch(knightlyDatabaseProvider.future);
  final rows = await db.query('book_note', where: 'bookId = ?', whereArgs: [id], orderBy: 'move');
  return {
    for (final row in rows)
      row['move']! as int: (
        move: row['move']! as int,
        label: row['label']! as String,
        place: row['place']! as int,
        note: row['note']! as String,
      ),
  }.lock;
}, name: 'BookNotesProvider');

/// A provider for [BookLibrary].
final bookLibraryProvider = Provider<BookLibrary>(
  (Ref ref) => BookLibrary(ref),
  name: 'BookLibraryProvider',
);

/// The books read in Knightly: their files, kept in the app's files, and their rows in Knightly's
/// database (not backed up, as the files aren't).
class BookLibrary(final Ref _ref) {
  /// The file of the book [id], a file of the [format] of the book.
  File fileOf(String id, {required String format}) => File('${_directory.path}/$id.$format');

  /// The cover picture of the book [id], if it has one.
  File coverOf(String id) => File('${_directory.path}/$id.cover');

  Directory get _directory {
    final support = _ref.read(preloadedDataProvider).requireValue.appSupportDirectory;
    if (support == null) throw Exception('App support directory is null.');
    return Directory('${support.path}/books');
  }

  /// Adds the book [bytes], an EPUB or a PDF by its [fileName], to the library, named after the file
  /// when it has no title.
  ///
  /// Throws an [EpubException] for an EPUB it can't read or one protected by DRM, a [BookException]
  /// for a PDF it can't open.
  Future<LibraryBook> add(String fileName, Uint8List bytes) async {
    final isPdf = fileName.toLowerCase().endsWith('.pdf');
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final fileTitle = fileName.replaceAll(RegExp(r'\.(epub|pdf)$', caseSensitive: false), '');
    await _directory.create(recursive: true);
    final LibraryBook book;
    if (isPdf) {
      final (:pages, :cover) = await _readPdf(bytes);
      if (cover != null) await coverOf(id).writeAsBytes(cover);
      book = (
        id: id,
        title: fileTitle,
        author: '',
        format: 'pdf',
        addedAt: DateTime.now(),
        openedAt: null,
        position: 0,
        blocks: pages,
        diagrams: 0,
        toCheck: 0,
      );
    } else {
      final opened = await compute(readBookForReading, bytes);
      if (opened.book.cover case final cover?) await coverOf(id).writeAsBytes(cover);
      book = (
        id: id,
        title: opened.book.title.trim().isNotEmpty ? opened.book.title.trim() : fileTitle,
        author: opened.book.author.trim(),
        format: 'epub',
        addedAt: DateTime.now(),
        openedAt: null,
        position: 0,
        blocks: opened.book.blocks.length,
        diagrams: knownDiagrams(opened),
        toCheck: 0,
      );
    }
    await fileOf(id, format: book.format).writeAsBytes(bytes, flush: true);
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.insert('book', {
      'id': book.id,
      'title': book.title,
      'author': book.author,
      'format': book.format,
      'addedAt': book.addedAt.millisecondsSinceEpoch,
      'openedAt': null,
      'position': 0,
      'blocks': book.blocks,
      'diagrams': book.diagrams,
    });
    _ref.invalidate(libraryProvider);
    return book;
  }

  /// The number of pages of the PDF [bytes], and its first page as a cover picture (PNG).
  Future<({int pages, Uint8List? cover})> _readPdf(Uint8List bytes) async {
    await pdfrxFlutterInitialize();
    final PdfDocument document;
    try {
      document = await PdfDocument.openData(bytes);
    } on PdfPasswordException {
      throw const BookException('This PDF is protected by a password.');
    } catch (_) {
      throw const BookException("Knightly couldn't open this PDF.");
    }
    try {
      if (document.pages.isEmpty) throw const BookException('This PDF has no pages.');
      Uint8List? cover;
      try {
        final page = document.pages.first;
        const width = 160.0;
        final rendered = await page.render(
          fullWidth: width,
          fullHeight: width * page.height / page.width,
          backgroundColor: 0xffffffff,
        );
        if (rendered != null) {
          final image = await rendered.createImage();
          rendered.dispose();
          cover = (await image.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
          image.dispose();
        }
      } catch (_) {
        // A book without a cover.
      }
      return (pages: document.pages.length, cover: cover);
    } finally {
      await document.dispose();
    }
  }

  /// Removes the book [id]: its row, bookmarks, last and open diagrams, and files.
  Future<void> remove(String id) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.delete('book', where: 'id = ?', whereArgs: [id]);
    await db.delete('book_bookmark', where: 'bookId = ?', whereArgs: [id]);
    await db.delete('book_diagram', where: 'bookId = ?', whereArgs: [id]);
    await db.delete('book_scanned_page', where: 'bookId = ?', whereArgs: [id]);
    await db.delete('book_note', where: 'bookId = ?', whereArgs: [id]);
    await db.delete(
      'kv',
      where: 'key IN (?, ?)',
      whereArgs: [_lastDiagramKey(id), _openDiagramKey(id)],
    );
    for (final file in [fileOf(id, format: 'epub'), fileOf(id, format: 'pdf'), coverOf(id)]) {
      if (await file.exists()) await file.delete();
    }
    _ref.invalidate(libraryProvider);
  }

  /// Notes that the book [id] was opened now.
  Future<void> markOpened(String id) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.update(
      'book',
      {'openedAt': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
    _ref.invalidate(libraryProvider);
  }

  /// Keeps where the reader is in the book [id]: at its block [position].
  Future<void> savePosition(String id, int position) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.update('book', {'position': position}, where: 'id = ?', whereArgs: [id]);
    _ref.invalidate(libraryProvider);
  }

  /// Keeps [note] on the move [move] of the book [id] (labelled [label], at [place]); an empty note
  /// removes it.
  Future<void> saveNote(
    String id, {
    required int move,
    required String label,
    required int place,
    required String note,
  }) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    if (note.trim().isEmpty) {
      await db.delete('book_note', where: 'bookId = ? AND move = ?', whereArgs: [id, move]);
    } else {
      await db.insert('book_note', {
        'bookId': id,
        'move': move,
        'label': label,
        'place': place,
        'note': note.trim(),
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    _ref.invalidate(bookNotesProvider(id));
  }

  /// The pages of the PDF book [id] already searched for diagrams.
  Future<Set<int>> scannedPages(String id) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    final rows = await db.query(
      'book_scanned_page',
      columns: ['page'],
      where: 'bookId = ?',
      whereArgs: [id],
    );
    return {for (final row in rows) row['page']! as int};
  }

  /// Keeps the [diagrams] found on the page [page] of the PDF book [id], and that the page was
  /// searched.
  Future<void> saveDiagrams(String id, int page, List<PdfDiagram> diagrams) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.transaction((txn) async {
      await txn.delete('book_diagram', where: 'bookId = ? AND page = ?', whereArgs: [id, page]);
      for (final d in diagrams) {
        await txn.insert('book_diagram', {
          'bookId': id,
          'page': page,
          'idx': d.index,
          'x0': d.box.left,
          'y0': d.box.top,
          'x1': d.box.right,
          'y1': d.box.bottom,
          'placement': d.placement,
          'orientation': d.orientation.name,
          'toPlay': d.toPlay?.name,
          'sure': d.sure ? 1 : 0,
          'unsure': d.unsure.join(','),
        });
      }
      await txn.insert('book_scanned_page', {
        'bookId': id,
        'page': page,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.rawUpdate(
        'UPDATE book SET diagrams = (SELECT COUNT(*) FROM book_diagram WHERE bookId = ?) '
        'WHERE id = ?',
        [id, id],
      );
    });
    _ref.invalidate(bookDiagramsProvider(id));
  }

  /// Keeps the side to play of the diagram [index] of the page [page] of the PDF book [id], as told.
  Future<void> setDiagramToPlay(String id, int page, int index, Side toPlay) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.update(
      'book_diagram',
      {'toPlay': toPlay.name},
      where: 'bookId = ? AND page = ? AND idx = ?',
      whereArgs: [id, page, index],
    );
    _ref.invalidate(bookDiagramsProvider(id));
  }

  /// Keeps the diagram [index] of the page [page] of the PDF book [id] as checked: its position read
  /// right ([placement], when fixed), no square left to check.
  Future<void> checkDiagram(String id, int page, int index, {String? placement}) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.update(
      'book_diagram',
      {'sure': 1, 'unsure': '', 'placement': ?placement},
      where: 'bookId = ? AND page = ? AND idx = ?',
      whereArgs: [id, page, index],
    );
    _ref.invalidate(bookDiagramsProvider(id));
    _ref.invalidate(libraryProvider);
  }

  /// Names the book [id] [title].
  Future<void> rename(String id, String title) async {
    if (title.trim().isEmpty) return;
    final db = await _ref.read(knightlyDatabaseProvider.future);
    await db.update('book', {'title': title.trim()}, where: 'id = ?', whereArgs: [id]);
    _ref.invalidate(libraryProvider);
  }

  /// Marks [mark] as the last diagram of the book [id] (in place of the one marked before), or
  /// removes the mark if it was on it.
  Future<void> toggleLastDiagram(String id, String mark) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    final key = _lastDiagramKey(id);
    final removed = await db.delete('kv', where: 'key = ? AND value = ?', whereArgs: [key, mark]);
    if (removed == 0) {
      await db.insert('kv', {
        'key': key,
        'value': mark,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    _ref.invalidate(bookLastDiagramProvider(id));
  }

  /// The diagram of the PDF book [id] left open ([pdfDiagramMark]) when the book was closed, to
  /// open again with the book; null when none.
  Future<String?> openDiagram(String id) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    final rows = await db.query('kv', where: 'key = ?', whereArgs: [_openDiagramKey(id)]);
    return rows.firstOrNull?['value'] as String?;
  }

  /// Keeps [mark] as the diagram open in the book [id], or none when null (back to the page).
  Future<void> setOpenDiagram(String id, String? mark) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    if (mark == null) {
      await db.delete('kv', where: 'key = ?', whereArgs: [_openDiagramKey(id)]);
    } else {
      await db.insert('kv', {
        'key': _openDiagramKey(id),
        'value': mark,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Adds a bookmark at the block [block] of the book [id], or removes it if there is one.
  Future<void> toggleBookmark(String id, int block) async {
    final db = await _ref.read(knightlyDatabaseProvider.future);
    final removed = await db.delete(
      'book_bookmark',
      where: 'bookId = ? AND block = ?',
      whereArgs: [id, block],
    );
    if (removed == 0) {
      await db.insert('book_bookmark', {
        'bookId': id,
        'block': block,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    _ref.invalidate(bookBookmarksProvider(id));
  }
}

LibraryBook _bookOf(Map<String, Object?> row) => (
  id: row['id']! as String,
  title: row['title']! as String,
  author: row['author']! as String,
  format: row['format']! as String,
  addedAt: DateTime.fromMillisecondsSinceEpoch(row['addedAt']! as int),
  openedAt: switch (row['openedAt']) {
    final int at => DateTime.fromMillisecondsSinceEpoch(at),
    _ => null,
  },
  position: row['position']! as int,
  blocks: row['blocks']! as int,
  diagrams: row['diagrams']! as int,
  toCheck: (row['toCheck'] as num?)?.toInt() ?? 0,
);

/// The colour of the reader's page.
enum BookPage() {
  light,
  sepia,
  dark,
}

/// How the reader shows a book: the size of its text, its moves with figurines or letters, the
/// colour of its page, and whether the screen stays on while it's open.
typedef BookReaderSettings = ({double textScale, bool figurines, BookPage page, bool keepScreenOn});

const _kReaderSettingsKey = 'knightly.bookReader';

/// The reader's settings, the same for every book.
final bookReaderSettingsProvider = NotifierProvider<BookReaderSettingsNotifier, BookReaderSettings>(
  BookReaderSettingsNotifier.new,
  name: 'BookReaderSettingsProvider',
);

class BookReaderSettingsNotifier() extends Notifier<BookReaderSettings> {
  /// The smallest and largest text sizes, as a scale of the normal size.
  static const minScale = 0.8;
  static const maxScale = 1.6;

  static const BookReaderSettings _defaults = (
    textScale: 1.0,
    figurines: true,
    page: BookPage.light,
    keepScreenOn: false,
  );

  @override
  BookReaderSettings build() {
    final stored = LichessBinding.instance.sharedPreferences.getString(_kReaderSettingsKey);
    if (stored != null) {
      try {
        final json = jsonDecode(stored) as Map<String, dynamic>;
        return (
          textScale: ((json['textScale'] as num?)?.toDouble() ?? 1.0).clamp(minScale, maxScale),
          figurines: json['figurines'] as bool? ?? true,
          page: BookPage.values.asNameMap()[json['page']] ?? BookPage.light,
          keepScreenOn: json['keepScreenOn'] as bool? ?? false,
        );
      } catch (_) {}
    }
    return _defaults;
  }

  Future<void> setTextScale(double scale) => _save((
    textScale: scale.clamp(minScale, maxScale),
    figurines: state.figurines,
    page: state.page,
    keepScreenOn: state.keepScreenOn,
  ));

  Future<void> setFigurines(bool figurines) => _save((
    textScale: state.textScale,
    figurines: figurines,
    page: state.page,
    keepScreenOn: state.keepScreenOn,
  ));

  Future<void> setPage(BookPage page) => _save((
    textScale: state.textScale,
    figurines: state.figurines,
    page: page,
    keepScreenOn: state.keepScreenOn,
  ));

  Future<void> setKeepScreenOn(bool keepScreenOn) => _save((
    textScale: state.textScale,
    figurines: state.figurines,
    page: state.page,
    keepScreenOn: keepScreenOn,
  ));

  Future<void> _save(BookReaderSettings settings) async {
    state = settings;
    await LichessBinding.instance.sharedPreferences.setString(
      _kReaderSettingsKey,
      jsonEncode({
        'textScale': settings.textScale,
        'figurines': settings.figurines,
        'page': settings.page.name,
        'keepScreenOn': settings.keepScreenOn,
      }),
    );
  }
}
