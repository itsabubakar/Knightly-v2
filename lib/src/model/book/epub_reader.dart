import 'dart:convert';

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
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const EpubException('This file is not an EPUB.');
  }
  String? read(String name) {
    final file = archive.findFile(name);
    final content = file?.readBytes();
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
  String meta(String name) =>
      opf.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == name)
          .firstOrNull
          ?.innerText
          .trim() ??
      '';
  final manifest = {
    for (final item in opf.descendants.whereType<XmlElement>().where((e) => e.name.local == 'item'))
      ?item.getAttribute('id'): item.getAttribute('href') ?? '',
  };
  final spine = [
    for (final ref in opf.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'itemref',
    ))
      if (manifest[ref.getAttribute('idref')] case final href? when href.isNotEmpty)
        p.posix.normalize(base == '.' ? href : '$base/$href'),
  ];
  final pages = [
    for (final page in spine)
      if (read(Uri.decodeFull(page)) ?? read(page) case final text?) ?html.parse(text).body,
  ];
  // The pictures the text uses often, without a piece name: the book's piece pictures (its
  // diagrams are each used once). A letter for each, the converter learns which piece it is.
  final uses = <String, int>{};
  for (final body in pages) {
    for (final img in body.querySelectorAll('p img, li img')) {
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
  final pictures = {for (final (i, src) in frequent.indexed) src: kPiecePictureLetters[i]};
  final blocks = <BookBlock>[];
  for (final body in pages) {
    for (final element in body.querySelectorAll('h1, h2, h3, h4, h5, h6, p, li')) {
      // A paragraph inside a list item is read once, as the paragraph.
      if (element.localName == 'li' && element.querySelector('p') != null) continue;
      final value = _textOf(element, pictures).replaceAll(RegExp(r'\s+'), ' ').trim();
      if (value.isEmpty) continue;
      blocks.add((text: value, heading: element.localName!.startsWith('h')));
    }
  }
  return (title: meta('title'), author: meta('creator'), blocks: blocks.toIList());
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
