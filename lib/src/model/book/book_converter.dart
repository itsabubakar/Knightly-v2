import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

/// A block of a book's text, in reading order: a heading or a paragraph.
typedef BookBlock = ({String text, bool heading});

/// Where and why a game's replay stopped: the move written in the book ([written], at [ply], the
/// number of moves before it) gave no legal move, or several. [candidates] are the legal moves
/// closest to it (SAN), the most likely first.
typedef BookProblem = ({int ply, String written, IList<String> candidates, bool ambiguous});

/// A move of a game from a book, with the book's comment on it and the side-lines found in the
/// text after it (each an alternative to this move, as SAN moves from the position before it).
typedef BookMove = ({String san, String comment, IList<IList<String>> variations});

/// A game found in a book: its title (the chapter's name), the book's part it's in, its PGN
/// headers, the text before its first move, its moves, and where it stopped if it didn't replay
/// to the end (with the book's text after that point).
typedef BookGame = ({
  String title,
  String? part,
  IMap<String, String> headers,
  String intro,
  IList<BookMove> moves,
  BookProblem? problem,
  String rest,
});

/// The book's figurines (Unicode chess symbols), as piece letters.
const _figurines = {
  '♔': 'K',
  '♚': 'K',
  '♕': 'Q',
  '♛': 'Q',
  '♖': 'R',
  '♜': 'R',
  '♗': 'B',
  '♝': 'B',
  '♘': 'N',
  '♞': 'N',
  '♙': '',
  '♟': '',
};

/// [text] with the book's chess written the way the converter reads it: figurines as letters,
/// castling with Os, ellipses as three dots, no hard spaces.
String normalizeChessText(String text) {
  var s = text;
  _figurines.forEach((figurine, letter) => s = s.replaceAll('$figurine︎', letter));
  _figurines.forEach((figurine, letter) => s = s.replaceAll(figurine, letter));
  return s
      .replaceAll(' ', ' ')
      .replaceAll('…', '...')
      .replaceAll(RegExp(r'\b0-0-0\b'), 'O-O-O')
      .replaceAll(RegExp(r'\b0-0\b'), 'O-O')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

final _san = RegExp(r'^([KQRBN?]?[a-h]?[1-8]?x?[a-h][1-8](=?[QRBN])?|O-O-O|O-O)[+#]?$');
final _number = RegExp(r'^(\d{1,3})(\.\.\.|\.)?$');
final _numberWithMove = RegExp(r'^(\d{1,3})(\.\.\.|\.)(.+)$');

/// [token] without what can follow a move: annotations (!, ?, ±...), brackets, punctuation.
String _clean(String token) => token
    .replaceAll(RegExp(r'^[(\[]+'), '')
    .replaceAll(RegExp(r'[)\],;:]+$'), '')
    .replaceAll(RegExp(r'[!?±∓⩲⩱∞=+−]*$'), '');

/// A sequence of moves found in a paragraph: where it starts (the number of moves before it) and
/// its moves as written, and how many of the paragraph's words it took.
typedef _Sequence = ({int startPly, List<String> sans, int words});

/// The move sequences of [text], and how many of its words are part of one.
({List<_Sequence> sequences, int words}) _sequencesOf(String text) {
  final tokens = text.split(' ').where((t) => t.isNotEmpty).toList();
  final sequences = <_Sequence>[];
  var i = 0;
  while (i < tokens.length) {
    // A move number, then a move: "17 Nxd5", "17. Nxd5", "17...Nxd5", "17... Nxd5", "1.e4".
    int? number;
    var black = false;
    String? firstMove;
    var used = 0;
    final clean = _clean(tokens[i]);
    if (_numberWithMove.firstMatch(clean) case final m? when _san.hasMatch(_strip(m.group(3)!))) {
      number = int.parse(m.group(1)!);
      black = m.group(2) == '...';
      firstMove = _strip(m.group(3)!);
      used = 1;
    } else if (_number.firstMatch(clean) case final m? when i + 1 < tokens.length) {
      var next = _clean(tokens[i + 1]);
      var skip = 0;
      // "17 ..." then the move.
      if (next == '...' && i + 2 < tokens.length) {
        black = true;
        next = _clean(tokens[i + 2]);
        skip = 1;
      }
      if (_san.hasMatch(_strip(next))) {
        number = int.parse(m.group(1)!);
        black = black || m.group(2) == '...';
        firstMove = _strip(next);
        used = 2 + skip;
      }
    }
    if (number == null || firstMove == null) {
      i++;
      continue;
    }
    final startPly = (number - 1) * 2 + (black ? 1 : 0);
    final sans = [firstMove];
    var words = used;
    var j = i + used;
    var ply = startPly + 1;
    while (j < tokens.length) {
      final t = _clean(tokens[j]);
      final expectedNumber = ply ~/ 2 + 1;
      if (_san.hasMatch(_strip(t)) && !_number.hasMatch(t)) {
        sans.add(_strip(t));
        ply++;
        j++;
        words++;
      } else if (_numberWithMove.firstMatch(t) case final m?
          when int.parse(m.group(1)!) == expectedNumber && _san.hasMatch(_strip(m.group(3)!))) {
        sans.add(_strip(m.group(3)!));
        ply++;
        j++;
        words++;
      } else if (_number.firstMatch(t) case final m?
          when int.parse(m.group(1)!) == expectedNumber && ply.isEven) {
        j++;
        words++;
      } else {
        break;
      }
    }
    sequences.add((startPly: startPly, sans: sans, words: words));
    i = j;
  }
  return (sequences: sequences, words: tokens.length);
}

/// Whether [text] starts with a move: a move number then a move.
bool _startsWithMove(String text) {
  final first = text.split(' ').first;
  // The move number itself, not a note's label ("3)", "2a)").
  if (!_number.hasMatch(first) && !_numberWithMove.hasMatch(first)) return false;
  return _sequencesOf(text.split(' ').take(4).join(' ')).sequences.isNotEmpty;
}

String _strip(String san) => san.replaceAll(RegExp(r'[!?]+$'), '').replaceAll(RegExp(r'[+#]$'), '');

/// Whether [heading] names a game ("Game 6", "Kasparov – Short, London 1993") rather than a part
/// of the book.
bool _isGameTitle(String heading) =>
    RegExp(r'\bGame \d+', caseSensitive: false).hasMatch(heading) ||
    RegExp(r'\S\s+(–|—|-|v|vs\.?)\s+\S').hasMatch(heading);

/// A game's title paragraph: "Game 6".
final _gameLine = RegExp(r'^Game \d+[.:]?$', caseSensitive: false);

/// The title and PGN headers of a game from the lines under its "Game N" paragraph: the players
/// ("A. Chernin – J. van der Wiel"), the event with its year, and the opening.
({String title, IMap<String, String> headers}) _titleOf(String gameLine, List<String> lines) {
  String? players;
  String? event;
  String? opening;
  for (final line in lines) {
    if (players == null && RegExp(r'\S\s+(–|—|-|v|vs\.?)\s+\S').hasMatch(line)) {
      players = line;
    } else if (event == null && RegExp(r'\b(1[5-9]\d\d|20\d\d)\b').hasMatch(line)) {
      event = line;
    } else {
      opening ??= line;
    }
  }
  final headers = _headersOf([players ?? '', ?event].join(', '));
  return (
    title: players == null ? gameLine : '$gameLine · $players',
    headers: {...headers.unlock, 'Opening': ?opening}.lock,
  );
}

/// The PGN headers read from a game's [title]: White, Black, and the year as the date.
IMap<String, String> _headersOf(String title) {
  var names = title.replaceFirst(RegExp(r'^\s*Game \d+\s*[:.·–—-]?\s*', caseSensitive: false), '');
  final year = RegExp(r'\b(1[5-9]\d\d|20\d\d)\b').firstMatch(names)?.group(1);
  final comma = names.indexOf(',');
  final event = comma >= 0 ? names.substring(comma + 1).replaceAll(year ?? '', '').trim() : '';
  if (comma >= 0) names = names.substring(0, comma);
  final players = names.split(RegExp(r'\s+(?:–|—|-|v|vs\.?)\s+'));
  return {
    'Event': event.isEmpty ? '?' : event.replaceAll(RegExp(r'[,\s]+$'), ''),
    'White': players.isNotEmpty && players[0].trim().isNotEmpty ? players[0].trim() : '?',
    'Black': players.length > 1 ? players[1].trim() : '?',
    'Date': year == null ? '????.??.??' : '$year.??.??',
  }.lock;
}

/// The legal moves of [position] closest to [written]: to the same square, by the same piece when
/// the book says which; the SAN of each.
List<String> _candidates(Position position, String written) {
  if (written.startsWith('O-O')) return const [];
  final m = RegExp(r'([a-h][1-8])(=?[QRBN])?$').firstMatch(written);
  final to = m == null ? null : Square.parse(m.group(1)!);
  if (to == null) return const [];
  final letter = RegExp('^[KQRBN?]').firstMatch(written)?.group(0);
  final role = switch (letter) {
    null => Role.pawn,
    '?' => null,
    final l => Role.fromChar(l.toLowerCase()),
  };
  final result = <String>[];
  for (final MapEntry(key: from, value: targets) in position.legalMoves.entries) {
    if (!targets.has(to)) continue;
    final piece = position.board.roleAt(from);
    if (role != null && piece != role) continue;
    final promotion = piece == Role.pawn && (to.rank == Rank.first || to.rank == Rank.eighth);
    final move = NormalMove(from: from, to: to, promotion: promotion ? Role.queen : null);
    result.add(position.makeSan(move).$2);
  }
  return result;
}

/// The games of a book, from its [blocks]: each found by its moves, replayed on a board.
///
/// A paragraph made mostly of moves is the main line; a move sequence inside prose that is legal
/// from an earlier position of the game is a side-line ([sideLines]); the prose is the comments.
/// A game starts at a main line beginning at move 1; the heading before it names it. A move that
/// gives no legal move (or several) stops the game there: [BookGame.problem] says why.
IList<BookGame> findBookGames(Iterable<BookBlock> blocks, {bool sideLines = true}) {
  final games = <BookGame>[];
  String? title;
  String? gameLine;

  /// Whether the book marks its games with "Game 6" lines: then only those start a game.
  var usesGameLines = false;
  String? part;
  var pendingIntro = <String>[];
  _GameBuilder? game;

  void finish() {
    if (game case final g? when g.moves.length >= kBookGameMinPlies || g.stopped) {
      games.add(g.build());
    }
    game = null;
  }

  for (final block in blocks) {
    final text = normalizeChessText(block.text);
    if (text.isEmpty) continue;
    if (block.heading) {
      if (_isGameTitle(text)) {
        finish();
        title = text;
      } else {
        finish();
        part = text;
        title = null;
      }
      pendingIntro = [];
      continue;
    }
    // "Game 6": the next game's title, the lines under it its players, event and opening.
    if (_gameLine.hasMatch(text)) {
      finish();
      usesGameLines = true;
      gameLine = text;
      title = null;
      pendingIntro = [];
      continue;
    }
    final (:sequences, :words) = _sequencesOf(text);
    final moveWords = sequences.fold(0, (sum, s) => sum + s.words);
    // The main line: a paragraph that starts with its moves, one run of them, mostly moves. Notes
    // have words between their lines, or lines in brackets.
    final isMainLine =
        sequences.length == 1 &&
        _startsWithMove(text) &&
        !text.contains('(') &&
        moveWords >= words * 0.6;
    if (isMainLine) {
      // Another game quoted from its first move, inside a game's notes: a comment.
      if (sequences.first.startPly == 0 && usesGameLines && gameLine == null && game != null) {
        game!.comment(text);
        continue;
      }
      if (sequences.first.startPly == 0 && (game?.moves.isNotEmpty ?? true)) {
        finish();
        // The short lines under "Game 6" are its players, event and opening; the rest its intro.
        final lines = gameLine == null
            ? const <String>[]
            : pendingIntro.takeWhile((l) => l.split(' ').length <= 10).take(3).toList();
        final named = gameLine == null ? null : _titleOf(gameLine, lines);
        game = _GameBuilder(
          title: named?.title ?? title ?? 'Game ${games.length + 1}',
          headers: named?.headers,
          part: part,
          intro: pendingIntro.skip(lines.length).join('\n\n'),
        );
        pendingIntro = [];
        gameLine = null;
      }
      final g = game;
      if (g == null) continue;
      // A paragraph of moves that don't continue the game is a side-line written on its own: a
      // comment, and its moves a side-line once the game's move there is known.
      if (!sequences.every((sequence) => g.playMainLine(sequence, sideLines: sideLines))) {
        g.comment(text);
        continue;
      }
      // The words around the moves of a main-line paragraph: a comment on the last move.
      final prose = text
          .split(' ')
          .where((t) => !_san.hasMatch(_strip(_clean(t))) && !_number.hasMatch(_clean(t)))
          .join(' ')
          .trim();
      if (prose.split(' ').length >= 3) g.comment(prose);
    } else if (game case final g?) {
      g.comment(text);
      if (sideLines) {
        for (final sequence in sequences) {
          g.addVariation(sequence);
        }
      }
    } else {
      pendingIntro.add(text);
    }
  }
  finish();
  return games.toIList();
}

/// A game being read: mutable while the blocks are read, then [build] freezes it.
class _GameBuilder({
  required final String title,
  required final String? part,
  required final String intro,
  final IMap<String, String>? headers,
}) {
  /// The side-lines met before the game's move they're an alternative to: added once it's played.
  final List<_Sequence> _later = [];

  /// The paragraphs of moves that didn't continue the game, since its last move: three in a row,
  /// and the first of them is where the game stops.
  final List<BookProblem> _failures = [];

  final List<String> moves = [];
  final List<StringBuffer> comments = [];
  final List<List<IList<String>>> variations = [];
  final List<Position> positions = [Chess.initial];
  final StringBuffer rest = StringBuffer();

  /// The stop, once there is one (at most one).
  final List<BookProblem> _problem = [];

  BookProblem? get problem => _problem.firstOrNull;
  set problem(BookProblem? value) {
    _problem.clear();
    if (value != null) _problem.add(value);
  }

  bool get stopped => _problem.isNotEmpty;

  void comment(String text) {
    if (stopped) {
      if (rest.isNotEmpty) rest.write('\n\n');
      rest.write(text);
      return;
    }
    if (comments.isEmpty) return;
    final c = comments.last;
    if (c.isNotEmpty) c.write(' ');
    c.write(text);
  }

  /// Plays [sequence] on as the game's main line. Returns false when it doesn't continue the game
  /// (its first move isn't legal there): then it's kept to try as a side-line later.
  bool playMainLine(_Sequence sequence, {required bool sideLines}) {
    if (stopped) return true;
    if (sequence.startPly < moves.length) {
      if (sideLines) addVariation(sequence);
      return true;
    }
    if (sequence.startPly > moves.length) {
      _later.add(sequence);
      return false;
    }
    var played = 0;
    for (final written in sequence.sans) {
      final position = positions.last;
      var move = written.contains('?') ? null : position.parseSan(written);
      if (move == null) {
        final candidates = _candidates(position, written);
        // A piece picture the converter couldn't read, but only one piece can go there.
        if (written.startsWith('?') && candidates.length == 1) {
          move = position.parseSan(candidates.single);
        } else {
          final failure = (
            ply: moves.length,
            written: written,
            candidates: candidates.toIList(),
            ambiguous: candidates.length > 1,
          );
          // Several pieces can make the move: the book's notation is unclear, not a side-line.
          if (failure.ambiguous || played > 0) {
            problem = failure;
            return true;
          }
          // No piece can make it: a side-line written on its own, most likely. Three in a row
          // that a piece could make, and the first is where the game stops.
          if (failure.candidates.isNotEmpty) _failures.add(failure);
          if (sideLines) _later.add(sequence);
          if (_failures.length >= 3) problem = _failures.first;
          return false;
        }
      }
      if (move == null) return true;
      final (next, san) = position.makeSan(move);
      moves.add(san);
      comments.add(StringBuffer());
      variations.add([]);
      positions.add(next);
      played++;
      _failures.clear();
      // The side-lines waiting for this move.
      for (final later in [..._later]) {
        if (later.startPly < moves.length) {
          _later.remove(later);
          addVariation(later);
        }
      }
    }
    return true;
  }

  /// [sequence] as a side-line, if it's legal from the position it starts in: the alternative to
  /// the game's move there (kept for later when that move isn't played yet).
  void addVariation(_Sequence sequence) {
    if (stopped) return;
    // Ahead of the game's moves: tried again once the game's move there is played.
    if (sequence.startPly >= moves.length) {
      _later.add(sequence);
      return;
    }
    var position = positions[sequence.startPly];
    final line = <String>[];
    for (final written in sequence.sans) {
      final move = position.parseSan(written);
      if (move == null) break;
      final (next, san) = position.makeSan(move);
      line.add(san);
      position = next;
    }
    // A line that is the game's own moves is a mention, not a side-line.
    final isGameMoves = [
      for (var i = 0; i < line.length && sequence.startPly + i < moves.length; i++)
        line[i] == moves[sequence.startPly + i],
    ].every((same) => same);
    if (line.isEmpty || isGameMoves) return;
    variations[sequence.startPly].add(line.toIList());
  }

  /// The game read, frozen. A move that never let the game continue, with a piece that could go
  /// there, is where it stops.
  BookGame build() => (
    title: title,
    part: part,
    headers: headers ?? _headersOf(title),
    intro: intro,
    moves: [
      for (var i = 0; i < moves.length; i++)
        (san: moves[i], comment: comments[i].toString(), variations: variations[i].toIList()),
    ].toIList(),
    problem: problem ?? _failures.where((f) => f.candidates.isNotEmpty).firstOrNull,
    rest: rest.toString(),
  );
}

/// The fewest moves a game found in a book has: shorter sequences of moves at the start of a line
/// are examples in the text, not games.
const kBookGameMinPlies = 6;

/// [game] with its stop resolved by playing [san] (one of its problem's candidates): the move is
/// added and the game stays stopped there, the rest of the book's text still its last comment;
/// [cut] instead keeps the game as it is, without the problem.
BookGame resolveBookProblem(BookGame game, {String? san, bool cut = false}) {
  final problem = game.problem;
  if (problem == null) return game;
  if (cut || san == null) {
    return (
      title: game.title,
      part: game.part,
      headers: game.headers,
      intro: game.intro,
      moves: game.moves,
      problem: null,
      rest: game.rest,
    );
  }
  return (
    title: game.title,
    part: game.part,
    headers: game.headers,
    intro: game.intro,
    moves: game.moves.add((san: san, comment: '', variations: const IListConst([]))),
    problem: null,
    rest: game.rest,
  );
}

/// [game] as PGN, for a study chapter: headers, the moves with the book's comments and its
/// side-lines, and the book's text after a stop as the last comment.
String bookGamePgn(BookGame game, {bool sideLines = true}) {
  String clean(String text) => text.replaceAll('{', '(').replaceAll('}', ')').trim();
  final out = StringBuffer();
  for (final MapEntry<String, String>(:key, :value) in [
    ...game.headers.entries,
    const MapEntry('Result', '*'),
  ]) {
    out.writeln('[$key "${value.replaceAll('"', "'")}"]');
  }
  out.writeln();
  if (game.intro.trim().isNotEmpty) out.write('{ ${clean(game.intro)} } ');
  String numbered(int ply, String san, {required bool force}) =>
      ply.isEven ? '${ply ~/ 2 + 1}. $san' : (force ? '${ply ~/ 2 + 1}... $san' : san);
  var forceNumber = true;
  for (var i = 0; i < game.moves.length; i++) {
    final move = game.moves[i];
    out.write('${numbered(i, move.san, force: forceNumber)} ');
    forceNumber = false;
    if (sideLines) {
      for (final line in move.variations) {
        out.write('(');
        for (var j = 0; j < line.length; j++) {
          out.write(numbered(i + j, line[j], force: j == 0));
          if (j < line.length - 1) out.write(' ');
        }
        out.write(') ');
        forceNumber = true;
      }
    }
    final isLast = i == game.moves.length - 1;
    final comment = [
      move.comment,
      if (isLast && game.rest.trim().isNotEmpty) game.rest,
    ].where((c) => c.trim().isNotEmpty).join('\n\n');
    if (comment.isNotEmpty) {
      out.write('{ ${clean(comment)} } ');
      forceNumber = true;
    }
  }
  out.write('*');
  return out.toString();
}

/// The position of [game] after [ply] of its moves, and the move that led to it.
({Position position, Move? lastMove}) bookPositionAt(BookGame game, int ply) {
  Position position = Chess.initial;
  Move? last;
  for (final move in game.moves.take(ply)) {
    final parsed = position.parseSan(move.san);
    if (parsed == null) break;
    position = position.play(parsed);
    last = parsed;
  }
  return (position: position, lastMove: last);
}
