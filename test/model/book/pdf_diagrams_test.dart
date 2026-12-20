import 'dart:ui' show Rect;

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/pdf_diagrams.dart';
import 'package:lichess_mobile/src/model/book/pdf_text.dart';

/// A diagram on [page] in the box [box] (fractions of the page from its top left).
PdfDiagram _diagram(int page, Rect box, String placement) => (
  page: page,
  index: 0,
  box: box,
  placement: placement,
  orientation: Side.white,
  toPlay: null,
  sure: true,
  unsure: const IListConst([]),
);

/// One line of text at [top] points from the top of a 100 point square page, 6 points a
/// character, 4 high.
PdfPageChars _line(String text, double top) => (
  text: text,
  boxes: [
    for (var i = 0; i < text.length; i++)
      // y goes up in the PDF: the bottom of the box is the top of the character on the page.
      Rect.fromLTRB(10 + i * 2.0, 100 - top - 4, 12 + i * 2.0, 100 - top),
  ],
);

void main() {
  test('the side to play, as books write it', () {
    expect(sideToPlayIn('Diagram 12. White to play and win'), Side.white);
    expect(sideToPlayIn('(37) Black to move'), Side.black);
    expect(sideToPlayIn('white wins'), Side.white);
    expect(sideToPlayIn('BLACK PLAYS'), Side.black);
    expect(sideToPlayIn('White, to move, draws'), Side.white);
    expect(sideToPlayIn('The white bishop is strong'), isNull);
  });

  test('the words of a page, and the caption under a diagram', () {
    final words = wordsOfPdfPage(_line('White to play', 62), pageWidth: 100, pageHeight: 100);
    expect(words.map((w) => w.text), ['White', 'to', 'play']);
    expect(words.first.box.top, closeTo(0.62, 1e-9));
    expect(words.first.box.left, closeTo(0.10, 1e-9));
    // A diagram from 10 % to 60 % of the page: its caption just under it.
    expect(sideToPlayNear(words, const Rect.fromLTRB(0.05, 0.1, 0.55, 0.6)), Side.white);
    // A diagram higher up: the words are too far under it.
    expect(sideToPlayNear(words, const Rect.fromLTRB(0.05, 0.0, 0.55, 0.3)), isNull);
    // A diagram to the right: not across from it.
    expect(sideToPlayNear(words, const Rect.fromLTRB(0.6, 0.1, 0.95, 0.6)), isNull);
  });

  test('a diagram showing the position after the move printed before it', () {
    final pdf = annotatePdfText([_line('1 e4 e5 2 Nf3 Nc6', 5), _line('3 Bb5 a6', 5)]);
    const heights = [100.0, 100.0];
    final afterNc6 = placementAfter(['e4', 'e5', 'Nf3', 'Nc6'])!;
    // Under the moves on the first page: the position after 2...Nc6.
    final linked = diagramMoveOf(
      pdf,
      _diagram(0, const Rect.fromLTRB(0.1, 0.2, 0.6, 0.7), afterNc6),
      heights,
    );
    expect(pdf.text.moves[linked!].line.last, 'Nc6');
    // A diagram of another position is left alone.
    expect(
      diagramMoveOf(
        pdf,
        _diagram(0, const Rect.fromLTRB(0.1, 0.2, 0.6, 0.7), Chess.initial.board.fen),
        heights,
      ),
      isNull,
    );
    // Above the moves on the second page: the last move before it is on the first page.
    final aboveSecond = diagramMoveOf(
      pdf,
      _diagram(1, const Rect.fromLTRB(0.1, 0.0, 0.6, 0.04), afterNc6),
      heights,
    );
    expect(aboveSecond, linked);
  });

  test('the unsure squares named, also on a board pictured from Black', () {
    final confidences = List.filled(64, 0.99)
      ..[0] = 0.5
      ..[12] = 0.6;
    expect(unsureSquares(confidences), ['a1', 'e2']);
    expect(unsureSquares(confidences, flipped: true), ['h8', 'd7']);
  });
}
