import 'dart:ui' show Rect;

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/book/pdf_text.dart';

/// A diagram found on a page of a PDF book.
typedef PdfDiagram = ({
  /// Its page, from 0, and its place among the page's diagrams.
  int page,
  int index,

  /// Its box on the page, as fractions of the page's width and height from its top left.
  Rect box,

  /// The position read, the FEN piece placement, the right way round.
  String placement,

  /// The side at the bottom of the diagram as printed.
  Side orientation,

  /// The side to play, from the diagram's caption ("White to play") or as told; null if unknown.
  Side? toPlay,

  /// Whether every square was read surely.
  bool sure,

  /// The squares not read surely ("d4"), to check against the page.
  IList<String> unsure,
});

/// A word on a page, with its box as fractions of the page's width and height from its top left.
typedef PageWord = ({String text, Rect box});

/// The words of [page], a page of [pageWidth] by [pageHeight] points.
List<PageWord> wordsOfPdfPage(
  PdfPageChars page, {
  required double pageWidth,
  required double pageHeight,
}) {
  final words = <PageWord>[];
  final text = StringBuffer();
  Rect? box;
  void close() {
    if (text.isNotEmpty && box != null) words.add((text: text.toString(), box: box!));
    text.clear();
    box = null;
  }

  for (var i = 0; i < page.text.length; i++) {
    final char = page.text[i];
    if (char.trim().isEmpty || i >= page.boxes.length || page.boxes[i].isEmpty) {
      close();
      continue;
    }
    final b = page.boxes[i];
    // y goes up in the PDF: the box's bottom is its top on the page.
    final onPage = Rect.fromLTRB(
      b.left / pageWidth,
      1 - b.bottom / pageHeight,
      b.right / pageWidth,
      1 - b.top / pageHeight,
    );
    text.write(char);
    box = box?.expandToInclude(onPage) ?? onPage;
  }
  close();
  return words;
}

final _toPlayPattern = RegExp(
  r'\b(white|black)\b[\s,]*(?:is\s+)?(?:to\s+(?:play|move)|plays|moves|wins|draws|mates|to\s+win|to\s+draw)',
  caseSensitive: false,
);

/// The side to play said in [text] ("White to play", "Black wins", "white moves"), null if none.
Side? sideToPlayIn(String text) {
  final match = _toPlayPattern.firstMatch(text);
  if (match == null) return null;
  return match.group(1)!.toLowerCase() == 'white' ? Side.white : Side.black;
}

/// The side to play said in the caption of the diagram in [box], from the [words] of its page: the
/// lines just under it, else just above it.
Side? sideToPlayNear(List<PageWord> words, Rect box) {
  final height = box.height;
  bool across(Rect w) =>
      w.center.dx > box.left - box.width * 0.1 && w.center.dx < box.right + box.width * 0.1;
  String textOf(bool Function(Rect) where) => [
    for (final word in words)
      if (across(word.box) && where(word.box)) word.text,
  ].join(' ');
  final below = textOf(
    (w) => w.top >= box.bottom - height * 0.02 && w.top <= box.bottom + height * 0.25,
  );
  final above = textOf(
    (w) => w.bottom <= box.top + height * 0.02 && w.bottom >= box.top - height * 0.15,
  );
  return sideToPlayIn(below) ?? sideToPlayIn(above);
}

/// The placement of the position after [line], SAN moves from the start position; null if one of
/// them isn't legal.
String? placementAfter(Iterable<String> line) {
  Position position = Chess.initial;
  for (final san in line) {
    final move = position.parseSan(san);
    if (move == null) return null;
    position = position.play(move);
  }
  return position.board.fen;
}

/// The move of the text that [diagram] shows the position after: the last move printed before it
/// (on an earlier page, or above it on its page), when its position is the diagram's. Null if
/// there is no such move.
///
/// [pageHeights] are the heights of the PDF's pages, in points.
int? diagramMoveOf(PdfBookText text, PdfDiagram diagram, List<double> pageHeights) {
  int? last;
  for (final (move, box) in text.boxes.indexed) {
    if (box == null || box.page > diagram.page) continue;
    if (box.page == diagram.page) {
      // y goes up in the PDF: the box's bottom is its top on the page.
      final top = 1 - box.box.bottom / pageHeights[box.page];
      if (top > diagram.box.top) continue;
    }
    if (last == null || move > last) last = move;
  }
  if (last == null) return null;
  return placementAfter(text.text.moves[last].line) == diagram.placement ? last : null;
}

/// The names of the squares whose [confidences] (a1 first, as read with White at the bottom) are
/// below [floor]; [flipped] when the board was turned round after reading (pictured from Black's
/// side).
IList<String> unsureSquares(List<double> confidences, {bool flipped = false, double floor = 0.7}) =>
    [
      for (final (i, c) in confidences.indexed)
        if (c < floor)
          if (flipped ? 63 - i : i case final square) '${'abcdefgh'[square % 8]}${square ~/ 8 + 1}',
    ].toIList();
