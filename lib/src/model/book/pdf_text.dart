import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';

/// A PDF page's text as the PDF has it: its characters (lines ended by a line break), and the box of
/// each one in the page's points, y going up from the bottom of the page as in a PDF (so a box's
/// [Rect.bottom] is its top on the page).
typedef PdfPageChars = ({String text, List<Rect> boxes});

/// Where a move of the text is printed: its page (from 0) and its box, in the page's points as in
/// [PdfPageChars].
typedef PdfMoveBox = ({int page, Rect box});

/// The chess in a PDF's text: the moves, replayed as in an EPUB ([annotateBookText], a paragraph of
/// the PDF being a block), with where each one is printed (null when it couldn't be found on the
/// page) and the page of each paragraph.
typedef PdfBookText = ({BookText text, IList<PdfMoveBox?> boxes, IList<int> blockPages});

/// A line of a page: its characters `[start, end)` in the page's text, and their box.
typedef _Line = ({int start, int end, Rect box});

/// The figurines a PDF may print for the piece letters.
const _figurineLetters = {
  '♔': 'K', '♕': 'Q', '♖': 'R', '♗': 'B', '♘': 'N', //
  '♚': 'K', '♛': 'Q', '♜': 'R', '♝': 'B', '♞': 'N',
};

/// A move as written in the text, without its number and marks: "Nf3" in "2.Nf3!".
final _sanPattern = RegExp(
  '(?:[KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h]x?[a-h]?[1-8](?:=[QRBN])?|O-O(?:-O)?)',
);

/// Finds the moves in the text of a PDF's [pages], and where each one is printed.
PdfBookText annotatePdfText(List<PdfPageChars> pages) {
  final blocks = <BookBlock>[];
  final blockPages = <int>[];

  /// For each block, the index in its page's text of each of its characters (-1 for a space put
  /// between two lines).
  final sources = <List<int>>[];
  for (final (pageIndex, page) in pages.indexed) {
    final lines = _linesOf(page);
    for (final paragraph in _paragraphsOf(lines)) {
      final text = StringBuffer();
      final source = <int>[];
      for (final line in paragraph) {
        if (text.isNotEmpty) {
          text.write(' ');
          source.add(-1);
        }
        for (var i = line.start; i < line.end; i++) {
          text.write(page.text[i]);
          source.add(i);
        }
      }
      blocks.add((text: text.toString(), heading: false));
      blockPages.add(pageIndex);
      sources.add(source);
    }
  }

  final text = annotateBookText(blocks);
  final boxes = List<PdfMoveBox?>.filled(text.moves.length, null);
  for (final (blockIndex, spans) in text.spans.indexed) {
    final page = pages[blockPages[blockIndex]];
    final source = sources[blockIndex];
    // The block's text with its figurines as letters and its zeros as castling's Os, the same length
    // as the block's text, so a move found in it is found in the page's text.
    final searchable = String.fromCharCodes([
      for (final i in source)
        switch (i < 0 ? ' ' : page.text[i]) {
          final c when _figurineLetters.containsKey(c) => _figurineLetters[c]!.codeUnitAt(0),
          '0' => 'O'.codeUnitAt(0),
          '…' => '.'.codeUnitAt(0),
          final c => c.codeUnitAt(0),
        },
    ]);
    var cursor = 0;
    for (final span in spans) {
      final move = span.move;
      if (move == null) continue;
      final san = _sanPattern.firstMatch(span.text.replaceAll('0', 'O'))?.group(0);
      if (san == null) continue;
      final at = searchable.indexOf(san, cursor);
      if (at < 0) continue;
      cursor = at + san.length;
      final charBoxes = [
        for (var i = at; i < at + san.length; i++)
          if (source[i] >= 0 && source[i] < page.boxes.length) page.boxes[source[i]],
      ].where((b) => !b.isEmpty);
      if (charBoxes.isEmpty) continue;
      boxes[move] = (
        page: blockPages[blockIndex],
        box: charBoxes.reduce((a, b) => a.expandToInclude(b)),
      );
    }
  }
  return (text: text, boxes: boxes.toIList(), blockPages: blockPages.toIList());
}

/// The lines of [page] with some text, in the page's order.
List<_Line> _linesOf(PdfPageChars page) {
  final lines = <_Line>[];
  var start = 0;
  void close(int end) {
    final boxes = [
      for (var i = start; i < end && i < page.boxes.length; i++)
        if (page.text[i].trim().isNotEmpty && !page.boxes[i].isEmpty) page.boxes[i],
    ];
    if (boxes.isNotEmpty) {
      lines.add((start: start, end: end, box: boxes.reduce((a, b) => a.expandToInclude(b))));
    }
  }

  for (var i = 0; i < page.text.length; i++) {
    if (page.text[i] == '\n' || page.text[i] == '\r') {
      close(i);
      start = i + 1;
    }
  }
  close(page.text.length);
  return lines;
}

/// [lines] grouped into paragraphs: a paragraph ends where the next line is further down than a
/// line's spacing, indented, or back up the page (a new column).
List<List<_Line>> _paragraphsOf(List<_Line> lines) {
  final paragraphs = <List<_Line>>[];
  for (final line in lines) {
    final previous = paragraphs.lastOrNull?.last;
    if (previous == null) {
      paragraphs.add([line]);
      continue;
    }
    final height = math.max(previous.box.height, line.box.height);
    // y goes up: the previous line's bottom is above this line's top.
    final gap = previous.box.top - line.box.bottom;
    final newParagraph =
        gap > height * 0.6 || gap < -height * 0.5 || line.box.left > previous.box.left + height;
    if (newParagraph) {
      paragraphs.add([line]);
    } else {
      paragraphs.last.add(line);
    }
  }
  return paragraphs;
}
