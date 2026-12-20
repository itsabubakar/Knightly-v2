import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/book_search.dart';

void main() {
  test('a move is compared however it is printed', () {
    expect(normalizeSearchMove('17…♗e6!!'), 'Be6');
    expect(normalizeSearchMove('17...Be6'), 'Be6');
    expect(normalizeSearchMove('12. Nxa4?'), 'Nxa4');
    expect(normalizeSearchMove('0-0+'), 'O-O');
    expect(normalizeSearchMove('Qxh7#'), 'Qxh7');
  });

  test('text: every place it is, ignoring case, with the text around it', () {
    final hits = searchBookText([
      (place: 0, text: 'The Queen sacrifice that made the game famous.'),
      (place: 3, text: 'No sacrifice here. Another queen sac, and a queen SAC again.'),
    ], 'queen sac');
    expect([for (final hit in hits) hit.place], [0, 3, 3]);
    final first = hits.first;
    expect(first.snippet.substring(first.start, first.end), 'Queen sac');
    expect(searchBookText([(place: 0, text: 'abc')], 'a'), isEmpty);
  });

  test('moves: found by their SAN, in the sentence they are in', () {
    final hits = searchBookMoves(
      [(move: 0, san: 'Nf3', place: 1), (move: 1, san: 'Be6!!', place: 2)],
      '♗e6',
      (place) => place == 2 ? 'Instead, 17…Be6!! offers the queen.' : '',
    );
    expect(hits, hasLength(1));
    expect(hits.single.move, 1);
    expect(hits.single.snippet.substring(hits.single.start, hits.single.end), 'Be6!!');
  });
}
