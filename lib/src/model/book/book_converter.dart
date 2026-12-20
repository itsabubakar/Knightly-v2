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
      // A diagram marker after a move: "3 Bc4 (D)".
      .replaceAll(RegExp(r'\s*\(D\)'), '')
      // A square misread with an l for a 1, after a piece: "K hl".
      .replaceAllMapped(
        RegExp('(?<=[KQRBN$kPiecePictureLetters] ?x?)([a-h])l(?![A-Za-z0-9])'),
        (m) => '${m.group(1)}1',
      )
      // A capture written with a capital X: "Xe4".
      .replaceAll(RegExp('X(?=[a-h][1-8])'), 'x')
      // A piece picture's letter with a space before its square: "L f3".
      .replaceAllMapped(
        RegExp('(?<![A-Za-z])([$kPiecePictureLetters]) ([a-h1-8]?x?[a-h][1-8])'),
        (m) => '${m.group(1)}${m.group(2)}',
      )
      .replaceAll('…', '...')
      // Black's dots spaced out or short: "12 . . . O-O", "22 .. Ba6".
      .replaceAllMapped(RegExp(r'(\d) ?\.(?: ?\.){1,2}(?!\.)'), (m) => '${m.group(1)}...')
      .replaceAll(RegExp(r'\b0-0-0\b'), 'O-O-O')
      .replaceAll(RegExp(r'\b0-0\b'), 'O-O')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// The letters standing for a book's piece pictures (one letter per picture, from the reader):
/// letters no move uses. The converter learns which piece each picture is.
const kPiecePictureLetters = 'JLMTUVWYZ';

final _san = RegExp(r'^([KQRBN?JLMTUVWYZ]?[a-h]?[1-8]?x?[a-h][1-8](=?[QRBN])?|O-O-O|O-O)[+#]?$');

/// [san] played in [position], or null: also for move text the chess library can't read.
Move? _parse(Position position, String san) {
  if (san.isEmpty || san.startsWith('x') || san.contains('?')) return null;
  if (kPiecePictureLetters.contains(san[0])) return null;
  try {
    return position.parseSan(san);
  } catch (_) {
    return null;
  }
}

/// Whether [written] is a move by a piece the book drew as a picture, or didn't name.
bool _unknownPiece(String written) =>
    written.startsWith('?') || written.startsWith('x') || kPiecePictureLetters.contains(written[0]);
final _number = RegExp(r'^(\d{1,3})(\.\.\.|\.)?$');
final _numberWithMove = RegExp(r'^(\d{1,3})(\.\.\.|\.)(.+)$');

/// [token] without what can follow a move: annotations (!, ?, ±...), brackets, punctuation.
String _clean(String token) => token
    .replaceAll(RegExp(r'^[(\[]+'), '')
    .replaceAll(RegExp(r'[)\],;:]+$'), '')
    .replaceAll(RegExp(r'[!?±∓⩲⩱∞=+−]*$'), '');

/// A sequence of moves found in a paragraph: where it starts (the number of moves before it) and
/// its moves as written, how many of the paragraph's words it took, and the word each move is (its
/// index among the paragraph's words).
typedef _Sequence = ({int startPly, List<String> sans, int words, List<int> moveWords});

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
    var firstWord = i;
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
        firstWord = i + 1 + skip;
        used = 2 + skip;
      }
    }
    if (number == null || firstMove == null) {
      i++;
      continue;
    }
    final startPly = (number - 1) * 2 + (black ? 1 : 0);
    final sans = [firstMove];
    final moveWords = [firstWord];
    var words = used;
    var j = i + used;
    var ply = startPly + 1;
    while (j < tokens.length) {
      final t = _clean(tokens[j]);
      final expectedNumber = ply ~/ 2 + 1;
      if (_san.hasMatch(_strip(t)) && !_number.hasMatch(t)) {
        sans.add(_strip(t));
        moveWords.add(j);
        ply++;
        j++;
        words++;
      } else if (_numberWithMove.firstMatch(t) case final m?
          when int.parse(m.group(1)!) == expectedNumber && _san.hasMatch(_strip(m.group(3)!))) {
        sans.add(_strip(m.group(3)!));
        moveWords.add(j);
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
    sequences.add((startPly: startPly, sans: sans, words: words, moveWords: moveWords));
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
  final letter = RegExp('^[KQRBN]').firstMatch(written)?.group(0);
  final unknown = _unknownPiece(written);
  final role = unknown
      ? null
      : letter == null
      ? Role.pawn
      : Role.fromChar(letter.toLowerCase());
  final result = <String>[];
  for (final MapEntry(key: from, value: targets) in position.legalMoves.entries) {
    if (!targets.has(to)) continue;
    final piece = position.board.roleAt(from);
    if (role != null && piece != role) continue;
    // A picture is a piece's: a pawn's move has no letter.
    if (unknown && piece == Role.pawn) continue;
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
IList<BookGame> findBookGames(Iterable<BookBlock> blocks, {bool sideLines = true}) =>
    _findGames(_withPiecePicturesNamed(blocks), sideLines: sideLines);

/// [blocks] with their chess normalized ([normalizeChessText]), and the piece pictures named.
///
/// A book drawing its pieces as pictures: first learn which piece each picture is, from the moves
/// where only one kind of piece can go, then read it with the pieces named.
List<BookBlock> _withPiecePicturesNamed(Iterable<BookBlock> blocks) {
  var read = [for (final b in blocks) (text: normalizeChessText(b.text), heading: b.heading)];
  final text = read.map((b) => b.text).join(' ');
  final letters = [
    for (final letter in kPiecePictureLetters.split(''))
      if (RegExp('(?<![A-Za-z])$letter(?=[a-h1-8]?x?[a-h][1-8])').hasMatch(text)) letter,
  ];
  // In rounds: the pictures named in one let the games go further in the next, where the others
  // get their votes.
  for (var round = 0; round < 4 && letters.isNotEmpty; round++) {
    final votes = <String, Map<Role, int>>{};
    _findGames(read, sideLines: false, votes: votes);
    final named = learnPiecePictures(votes);
    if (named.isEmpty) break;
    letters.removeWhere(named.containsKey);
    read = [
      for (final b in read)
        (
          text: b.text.replaceAllMapped(
            RegExp('(?<![A-Za-z])[$kPiecePictureLetters](?=[a-h1-8]?x?[a-h][1-8])'),
            (m) => named[m.group(0)!] ?? m.group(0)!,
          ),
          heading: b.heading,
        ),
    ];
  }
  return read;
}

/// The piece each picture is, from the [votes] of the moves only one kind of piece could make: the
/// most voted piece of each picture, as its letter.
Map<String, String> learnPiecePictures(Map<String, Map<Role, int>> votes) => {
  for (final MapEntry(key: letter, value: byRole) in votes.entries)
    if (byRole.isNotEmpty)
      letter: byRole.entries.reduce((a, b) => a.value >= b.value ? a : b).key.uppercaseLetter,
};

IList<BookGame> _findGames(
  Iterable<BookBlock> blocks, {
  required bool sideLines,
  Map<String, Map<Role, int>>? votes,
}) {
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
          votes: votes,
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

  /// When learning a book's piece pictures: each picture's votes, a vote per move only one kind
  /// of piece could make.
  final Map<String, Map<Role, int>>? votes,
  required final String? part,
  required final String intro,
  final IMap<String, String>? headers,
}) {
  /// The side-lines met before the game's move they're an alternative to: added once it's played.
  final List<_Sequence> _later = [];

  /// The paragraphs of moves that didn't continue the game, since its last move: three in a row,
  /// and the first of them is where the game stops.
  final List<BookProblem> _failures = [];

  /// Since the game's last move: the first move of the main line that wasn't legal (even with no
  /// piece that could make it), and the moves ahead of it the book's main line went on with.
  final List<BookProblem> _firstStop = [];
  final Set<int> _aheadPlies = {};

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
    // Black's dots on White's move (or the other way round): the move written one turn ahead,
    // and legal now.
    if (sequence.startPly == moves.length + 1 &&
        _parse(positions.last, sequence.sans.first) != null) {
      return playMainLine((
        startPly: moves.length,
        sans: sequence.sans,
        words: sequence.words,
        moveWords: sequence.moveWords,
      ), sideLines: sideLines);
    }
    if (sequence.startPly > moves.length) {
      _later.add(sequence);
      _aheadPlies.add(sequence.startPly);
      return false;
    }
    var played = 0;
    for (final written in sequence.sans) {
      final position = positions.last;
      var move = _parse(position, written);
      if (move == null) {
        final candidates = _candidates(position, written);
        // A piece picture: a vote for the piece, when all the moves that fit are that kind of
        // piece's (two rooks that can go there are still rooks).
        final letter = written[0];
        final allVotes = votes;
        if (allVotes != null && kPiecePictureLetters.contains(letter) && candidates.isNotEmpty) {
          final roles = {
            for (final san in candidates)
              if (_parse(position, san) case NormalMove(:final from)) position.board.roleAt(from),
          };
          if (roles.length == 1 && roles.single != null) {
            final byRole = allVotes.putIfAbsent(letter, () => {});
            byRole[roles.single!] = (byRole[roles.single!] ?? 0) + 1;
          }
        }
        // A piece picture the converter couldn't read, but only one piece can go there.
        if (_unknownPiece(written) && candidates.length == 1) {
          move = _parse(position, candidates.single);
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
          if (_firstStop.isEmpty) _firstStop.add(failure);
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
      _firstStop.clear();
      _aheadPlies.clear();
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
      final move = _parse(position, written);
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
    problem:
        problem ??
        _failures.where((f) => f.candidates.isNotEmpty).firstOrNull ??
        // The book's main line goes on for several more moves: the game stops at that move.
        (_aheadPlies.where((ply) => ply > moves.length).length >= 2
            ? _firstStop.firstOrNull
            : null),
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
    final parsed = _parse(position, move.san);
    if (parsed == null) break;
    position = position.play(parsed);
    last = parsed;
  }
  return (position: position, lastMove: last);
}

/// A piece of a book's paragraph, for the reader: plain text, or a move ([move] is its index in
/// [BookText.moves]) the reader can tap to see its position.
typedef BookSpan = ({String text, int? move});

/// A move written in a book's text: the moves (SAN) from the start position to the position after
/// it, and the paragraph it's in (its index in the book's blocks).
typedef BookTextMove = ({IList<String> line, int block});

/// The chess of a book's text, for the reader: each block's text in [spans] (normalized, with the
/// piece pictures named), and the moves written in it, in reading order.
typedef BookText = ({IList<IList<BookSpan>> spans, IList<BookTextMove> moves});

/// How many of the most recent side-lines a move sequence is tried from, after the game's moves.
const _kRecentLines = 6;

/// The moves of a book's [blocks], each replayed to its position, for the reader.
///
/// A paragraph made mostly of moves, starting with one, is the main line: its moves continue the
/// game (or, from move 1, start a new one). Moves inside prose are side-lines: played from the
/// game's position at their move number, or else from one of the side-lines just before (a
/// side-line of a side-line). A move that can't be played ends its sequence: the words after it
/// stay text.
BookText annotateBookText(Iterable<BookBlock> blocks) {
  final read = _withPiecePicturesNamed(blocks);
  final spans = <IList<BookSpan>>[];
  final moves = <BookTextMove>[];
  var game = (line: <String>[], positions: <Position>[Chess.initial]);
  final recent = <({List<String> line, List<Position> positions})>[];

  for (final (index, block) in read.indexed) {
    final text = block.text;
    if (text.isEmpty) {
      spans.add(const IListConst([]));
      continue;
    }
    final (:sequences, :words) = _sequencesOf(text);
    final moveWords = sequences.fold(0, (sum, s) => sum + s.words);
    final isMainLine = !block.heading && _startsWithMove(text) && moveWords >= words * 0.6;
    final moveOfWord = <int, int>{};
    for (final sequence in sequences) {
      ({List<String> line, List<Position> positions, int played})? playFrom(
        ({List<String> line, List<Position> positions}) base,
      ) {
        if (sequence.startPly > base.line.length) return null;
        final line = base.line.sublist(0, sequence.startPly);
        final positions = base.positions.sublist(0, sequence.startPly + 1);
        var played = 0;
        for (final written in sequence.sans) {
          final move = _parse(positions.last, written);
          if (move == null) break;
          final (next, san) = positions.last.makeSan(move);
          line.add(san);
          positions.add(next);
          played++;
        }
        return played == 0 ? null : (line: line, positions: positions, played: played);
      }

      final bases = sequence.startPly == 0
          ? [
              (line: <String>[], positions: <Position>[Chess.initial]),
            ]
          : [game, ...recent];
      ({List<String> line, List<Position> positions, int played})? best;
      var fromGame = false;
      for (final (i, base) in bases.indexed) {
        final result = playFrom(base);
        if (result == null) continue;
        if (best == null || result.played > best.played) {
          best = result;
          fromGame = sequence.startPly > 0 && i == 0;
        }
        if (result.played == sequence.sans.length) break;
      }
      if (best == null) continue;
      if (isMainLine &&
          (sequence.startPly == 0 || (fromGame && sequence.startPly == game.line.length))) {
        if (sequence.startPly == 0) recent.clear();
        game = (line: best.line, positions: best.positions);
      } else {
        recent.insert(0, (line: best.line, positions: best.positions));
        if (recent.length > _kRecentLines) recent.removeLast();
      }
      for (var k = 0; k < best.played; k++) {
        moveOfWord[sequence.moveWords[k]] = moves.length;
        moves.add((line: best.line.take(sequence.startPly + k + 1).toIList(), block: index));
      }
    }
    // The text in pieces: the words between the moves, and each move on its own.
    final tokens = text.split(' ').where((t) => t.isNotEmpty).toList();
    final pieces = <BookSpan>[];
    final plain = StringBuffer();
    for (final (i, token) in tokens.indexed) {
      final space = i < tokens.length - 1 ? ' ' : '';
      if (moveOfWord[i] case final move?) {
        if (plain.isNotEmpty) pieces.add((text: plain.toString(), move: null));
        plain.clear();
        pieces.add((text: token, move: move));
        plain.write(space);
      } else {
        plain.write('$token$space');
      }
    }
    if (plain.isNotEmpty) pieces.add((text: plain.toString(), move: null));
    spans.add(pieces.toIList());
  }
  return (spans: spans.toIList(), moves: moves.toIList());
}

/// The move a diagram at [block] shows the position after: the last move written in the
/// [within] blocks before it, or null when there's none that close.
int? diagramMove(BookText text, int block, {int within = 4}) {
  int? found;
  for (final (i, move) in text.moves.indexed) {
    if (move.block >= block) break;
    if (move.block >= block - within) found = i;
  }
  return found;
}
