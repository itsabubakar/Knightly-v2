import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/pdf_text.dart';

/// A page as a PDF gives its text: [paragraphs] of lines, each character 6 points wide and each line
/// 10 high, 12 apart, with 10 more between paragraphs; y going up from the bottom of an 800 point
/// page.
PdfPageChars _page(List<List<String>> paragraphs) {
  final text = StringBuffer();
  final boxes = <Rect>[];
  var top = 780.0;
  for (final paragraph in paragraphs) {
    for (final line in paragraph) {
      if (text.isNotEmpty) {
        text.write('\n');
        boxes.add(Rect.zero);
      }
      for (final (i, char) in line.split('').indexed) {
        text.write(char);
        boxes.add(Rect.fromLTRB(40 + i * 6.0, top - 10, 46 + i * 6.0, top));
      }
      top -= 12;
    }
    top -= 10;
  }
  return (text: text.toString(), boxes: boxes);
}

void main() {
  test('the moves of a game across lines and pages, each with where it is printed', () {
    final pdf = annotatePdfText([
      _page([
        ['A famous game, played at the opera.'],
        ['1 e4 e5 2 ♘f3 d6 3 d4', '♗g4'],
      ]),
      _page([
        ['4 dxe5 ♗xf3'],
      ]),
    ]);
    final lines = [for (final move in pdf.text.moves) move.line.last];
    expect(lines, ['e4', 'e5', 'Nf3', 'd6', 'd4', 'Bg4', 'dxe5', 'Bxf3']);
    // The game's paragraph, its two lines joined, continues on the next page.
    expect(pdf.blockPages, [0, 0, 1]);
    expect(pdf.text.moves.last.line, ['e4', 'e5', 'Nf3', 'd6', 'd4', 'Bg4', 'dxe5', 'Bxf3']);

    // 2 ♘f3: characters 10 to 12 of the game's first line (y 748 to 758).
    expect(pdf.boxes[2], (
      page: 0,
      box: const Rect.fromLTRB(40 + 10 * 6.0, 748, 46 + 12 * 6.0, 758),
    ));
    // ♗g4 on the paragraph's second line.
    expect(pdf.boxes[5], (page: 0, box: const Rect.fromLTRB(40, 736, 58, 746)));
    // ♗xf3 on the second page.
    expect(pdf.boxes[7]!.page, 1);
    expect(pdf.boxes[7]!.box.left, 40 + 7 * 6.0);
  });

  test('a line in the prose, written with zeros and an ellipsis', () {
    final pdf = annotatePdfText([
      _page([
        ['1 e4 e5 2 Nf3 Nc6 3 Bb5 a6 4 Ba4 Nf6'],
        ['The quiet 4…Be7 5 0-0 is also played, and', 'safe.'],
      ]),
    ]);
    final castles = pdf.text.moves.indexWhere((m) => m.line.last == 'O-O');
    expect(pdf.text.moves[castles].line, [
      'e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'a6', 'Ba4', 'Be7', 'O-O', //
    ]);
    // "0-0" at characters 18 to 20 of the prose's first line.
    expect(pdf.boxes[castles]!.box.left, 40 + 18 * 6.0);
    expect(pdf.boxes[castles]!.box.right, 46 + 20 * 6.0);
  });
}
