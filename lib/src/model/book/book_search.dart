import 'package:fast_immutable_collections/fast_immutable_collections.dart';

/// A place in a book to search: an EPUB's block of text, a PDF's page.
typedef BookSearchPlace = ({int place, String text});

/// A move of a book to search: its index in the book's moves, as printed (SAN), and where it is.
typedef BookSearchMove = ({int move, String san, int place});

/// What a search found: where ([place]), the move found ([move], for a move search), and a
/// [snippet] of the text around it, with the part found from [start] to [end].
typedef BookSearchHit = ({int place, int? move, String snippet, int start, int end});

/// The most results a search gives.
const kMaxSearchHits = 200;

/// The letters of the figurines, to search moves however they're printed.
const _figurineLetters = {
  '♔': 'K', '♕': 'Q', '♖': 'R', '♗': 'B', '♘': 'N', //
  '♚': 'K', '♛': 'Q', '♜': 'R', '♝': 'B', '♞': 'N',
};

/// [move] as written in a search or a book ("17…♗e6!!", "Be6", "0-0"), reduced to compare it:
/// without its number, check and comment signs, with letters for figurines and O for castling.
String normalizeSearchMove(String move) {
  var san = move.trim();
  for (final MapEntry(:key, :value) in _figurineLetters.entries) {
    san = san.replaceAll(key, value);
  }
  return san
      .replaceAll('︎', '')
      .replaceFirst(RegExp(r'^\d+\s*(\.\.\.|…|\.)\s*'), '')
      .replaceAll('0', 'O')
      .replaceAll(RegExp(r'[+#!?\s]'), '');
}

/// The places of [places] where [query] is, ignoring case: each with a snippet of the text around
/// it.
IList<BookSearchHit> searchBookText(Iterable<BookSearchPlace> places, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.length < 2) return const IListConst([]);
  final hits = <BookSearchHit>[];
  for (final (:place, :text) in places) {
    final haystack = text.toLowerCase();
    var from = 0;
    while (hits.length < kMaxSearchHits) {
      final at = haystack.indexOf(needle, from);
      if (at < 0) break;
      hits.add(_hit(place, null, text, at, at + needle.length));
      from = at + needle.length;
    }
    if (hits.length >= kMaxSearchHits) break;
  }
  return hits.toIList();
}

/// The moves of [moves] that are the move [query], however either is printed ("Be6" finds ♗e6!!
/// and 17...Be6), with the text of their place around them.
IList<BookSearchHit> searchBookMoves(
  Iterable<BookSearchMove> moves,
  String query,
  String Function(int place) textOf,
) {
  final wanted = normalizeSearchMove(query);
  if (wanted.length < 2) return const IListConst([]);
  final hits = <BookSearchHit>[];
  for (final (:move, :san, :place) in moves) {
    if (normalizeSearchMove(san) != wanted) continue;
    final text = textOf(place);
    final at = text.indexOf(san);
    hits.add(
      at < 0
          ? (place: place, move: move, snippet: san, start: 0, end: san.length)
          : _hit(place, move, text, at, at + san.length),
    );
    if (hits.length >= kMaxSearchHits) break;
  }
  return hits.toIList();
}

/// The text around [start]..[end] of [text], about a line's worth.
BookSearchHit _hit(int place, int? move, String text, int start, int end) {
  const around = 40;
  final from = (start - around).clamp(0, text.length);
  final to = (end + around).clamp(0, text.length);
  final prefix = from > 0 ? '…' : '';
  final snippet = '$prefix${text.substring(from, to)}${to < text.length ? '…' : ''}'.replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  // The part found, in the snippet (whitespace before it squeezed as in the snippet).
  final before = '$prefix${text.substring(from, start)}'.replaceAll(RegExp(r'\s+'), ' ');
  final found = text.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
  return (
    place: place,
    move: move,
    snippet: snippet,
    start: before.length,
    end: before.length + found.length,
  );
}
