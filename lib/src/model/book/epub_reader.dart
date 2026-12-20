import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// A book read from an EPUB: its title and author, and its text in reading order.
typedef EpubBook = ({String title, String author, IList<BookBlock> blocks});

/// Why an EPUB couldn't be read.
class const EpubException(final String message) implements Exception {
  @override
  String toString() => message;
}

/// The piece names a book's piece pictures can have as their description (alt text).
const _pieceAlts = {
  'k': 'K',
  'king': 'K',
  'q': 'Q',
  'queen': 'Q',
  'r': 'R',
  'rook': 'R',
  'b': 'B',
  'bishop': 'B',
  'n': 'N',
  'knight': 'N',
  's': 'N',
  'p': '',
  'pawn': '',
};

/// Reads the EPUB [bytes]: its pages in the book's reading order (its spine), each as headings and
/// paragraphs. Piece pictures inside the text become their letter when their description says
/// which piece, "?" otherwise (the converter works out the piece from the moves).
///
/// Throws an [EpubException] for a file that isn't an EPUB, or one protected by DRM.
EpubBook readEpub(List<int> bytes) {
  final epub = _open(bytes);
  final blocks = <BookBlock>[];
  for (final page in epub.pages) {
    for (final element in page.body.querySelectorAll('h1, h2, h3, h4, h5, h6, p, li')) {
      // A paragraph inside a list item is read once, as the paragraph.
      if (element.localName == 'li' && element.querySelector('p') != null) continue;
      final value = _textOf(element, epub.pictures).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value.isEmpty) continue;
      blocks.add((text: value, heading: element.localName!.startsWith('h')));
    }
  }
  return (title: epub.title, author: epub.author, blocks: blocks.toIList());
}

/// A block of a book read for the reader: text (a heading or a paragraph), or a picture on its own
/// ([image], its path in the EPUB, the text empty), usually a diagram.
typedef ReaderBlock = ({String text, bool heading, String? image});

/// A book read for the reader: its title, author, cover (the picture's bytes, if it has one), its
/// blocks in reading order, and the pictures they show, by path.
typedef ReaderBook = ({
  String title,
  String author,
  Uint8List? cover,
  IList<ReaderBlock> blocks,
  IMap<String, Uint8List> images,
});

/// Reads the EPUB [bytes] for the reader: as [readEpub], with the pictures standing on their own
/// (diagrams) in their place, and the cover.
///
/// Throws an [EpubException] for a file that isn't an EPUB, or one protected by DRM.
ReaderBook readEpubForReading(List<int> bytes) {
  final epub = _open(bytes);
  final blocks = <ReaderBlock>[];
  final images = <String, Uint8List>{};
  for (final page in epub.pages) {
    final dir = p.posix.dirname(page.path);
    for (final element in page.body.querySelectorAll('h1, h2, h3, h4, h5, h6, p, li, img')) {
      if (element.localName == 'img') {
        final src = element.attributes['src'] ?? '';
        final alt = (element.attributes['alt'] ?? '').trim().toLowerCase();
        // A piece in the text, or a picture inside a paragraph's words: part of the text.
        if (src.isEmpty || epub.pictures.containsKey(src) || _pieceAlts.containsKey(alt)) continue;
        final paragraph = _closest(element, const {'p', 'li'});
        if (paragraph != null && _textOf(paragraph, epub.pictures).trim().isNotEmpty) continue;
        final path = p.posix.normalize(p.posix.join(dir, Uri.decodeFull(src)));
        final data = epub.readBytes(path);
        if (data == null) continue;
        images[path] = data;
        blocks.add((text: '', heading: false, image: path));
        continue;
      }
      if (element.localName == 'li' && element.querySelector('p') != null) continue;
      final value = _textOf(element, epub.pictures).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value.isEmpty) continue;
      blocks.add((text: value, heading: element.localName!.startsWith('h'), image: null));
    }
  }
  return (
    title: epub.title,
    author: epub.author,
    cover: epub.cover,
    blocks: blocks.toIList(),
    images: images.lock,
  );
}

/// The nearest of [element]'s ancestors named one of [names].
dom.Element? _closest(dom.Element element, Set<String> names) {
  var parent = element.parent;
  while (parent != null) {
    if (names.contains(parent.localName)) return parent;
    parent = parent.parent;
  }
  return null;
}

/// An EPUB opened: its title, author and cover, its pages in reading order (each with its path),
/// the letters standing for its piece pictures, and its files' bytes by path.
typedef _Epub = ({
  String title,
  String author,
  Uint8List? cover,
  List<({String path, dom.Element body})> pages,
  Map<String, String> pictures,
  Uint8List? Function(String path) readBytes,
});

_Epub _open(List<int> bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const EpubException('This file is not an EPUB.');
  }
  Uint8List? readBytes(String name) => archive.findFile(name)?.readBytes();
  String? read(String name) {
    final content = readBytes(name);
    return content == null ? null : utf8.decode(content, allowMalformed: true);
  }

  if (archive.findFile('META-INF/encryption.xml') != null) {
    throw const EpubException(
      'This book is protected (DRM): Knightly can only read DRM-free books.',
    );
  }
  final container = read('META-INF/container.xml');
  if (container == null) throw const EpubException('This file is not an EPUB.');
  final opfPath = XmlDocument.parse(container)
      .findAllElements('rootfile')
      .firstOrNull
      ?.getAttribute('full-path');
  final opfText = opfPath == null ? null : read(opfPath);
  if (opfPath == null || opfText == null) throw const EpubException('This EPUB has no contents.');
  final opf = XmlDocument.parse(opfText);
  final base = p.posix.dirname(opfPath);
  String inBook(String href) => p.posix.normalize(base == '.' ? href : '$base/$href');
  String meta(String name) =>
      opf.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == name)
          .firstOrNull
          ?.innerText
          .trim() ??
      '';
  final items = opf.descendants.whereType<XmlElement>().where((e) => e.name.local == 'item');
  final manifest = {
    for (final item in items) ?item.getAttribute('id'): item.getAttribute('href') ?? '',
  };
  final spine = [
    for (final ref in opf.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'itemref',
    ))
      if (manifest[ref.getAttribute('idref')] case final href? when href.isNotEmpty) inBook(href),
  ];
  final pages = [
    for (final page in spine)
      if (read(Uri.decodeFull(page)) ?? read(page) case final text?)
        if (html.parse(text).body case final body?) (path: Uri.decodeFull(page), body: body),
  ];
  // The cover: the item marked as the cover image (EPUB 3), or named by the cover meta (EPUB 2).
  final coverId = opf.descendants
      .whereType<XmlElement>()
      .where((e) => e.name.local == 'meta' && e.getAttribute('name') == 'cover')
      .firstOrNull
      ?.getAttribute('content');
  final coverHref =
      items
          .where((e) => (e.getAttribute('properties') ?? '').split(' ').contains('cover-image'))
          .firstOrNull
          ?.getAttribute('href') ??
      (coverId == null ? null : manifest[coverId]);
  final cover = coverHref == null ? null : readBytes(Uri.decodeFull(inBook(coverHref)));
  // The pictures the text uses often, without a piece name: the book's piece pictures (its
  // diagrams are each used once). A letter for each, the converter learns which piece it is.
  final uses = <String, int>{};
  for (final page in pages) {
    for (final img in page.body.querySelectorAll('p img, li img')) {
      final src = img.attributes['src'] ?? '';
      if (!_pieceAlts.containsKey((img.attributes['alt'] ?? '').trim().toLowerCase())) {
        uses[src] = (uses[src] ?? 0) + 1;
      }
    }
  }
  final frequent =
      (uses.entries.where((e) => e.value >= 20).toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .take(kPiecePictureLetters.length)
          .map((e) => e.key)
          .toList();
  return (
    title: meta('title'),
    author: meta('creator'),
    cover: cover,
    pages: pages,
    pictures: {for (final (i, src) in frequent.indexed) src: kPiecePictureLetters[i]},
    readBytes: readBytes,
  );
}

/// The text of [element], with its piece pictures as letters: the piece's when the picture's
/// description names it, the picture's own letter in [pictures] otherwise.
String _textOf(dom.Element element, Map<String, String> pictures) {
  final out = StringBuffer();
  void walk(dom.Node node) {
    if (node is dom.Text) {
      out.write(node.text);
    } else if (node is dom.Element) {
      if (node.localName == 'img') {
        final alt = (node.attributes['alt'] ?? '').trim().toLowerCase();
        out.write(
          _pieceAlts[alt] ?? pictures[node.attributes['src'] ?? ''] ?? (alt.length <= 2 ? '?' : ''),
        );
      } else if (node.localName == 'br') {
        out.write(' ');
      } else {
        node.nodes.forEach(walk);
      }
    }
  }

  walk(element);
  return out.toString();
}
