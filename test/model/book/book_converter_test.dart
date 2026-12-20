import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';

/// A made-up book: a part, a game in figurine notation with a side-line in its prose, and a game
/// whose third move is written ambiguously.
const List<BookBlock> _book = [
  (text: 'Part 1 · Attack', heading: true),
  (text: 'Game 1 · Morphy – Duke Karl, Paris 1858', heading: true),
  (text: 'A famous game, played at the opera.', heading: false),
  (text: '1 e4 e5 2 ♘f3 d6 3 d4 ♗g4', heading: false),
  (text: 'Black pins the knight. After 3...exd4 4 ♕xd4 White is better.', heading: false),
  (text: '4 dxe5 ♗xf3 5 ♕xf3 dxe5 6 ♗c4 ♘f6 7 ♕b3 ♕e7 8 ♘c3', heading: false),
  (text: 'White develops with tempo.', heading: false),
  (text: 'Game 2 · Test – Typo, Nowhere 2000', heading: true),
  (text: '1 d4 d5 2 ♘f3 ♘f6 3 ♘d2 e6', heading: false),
  (text: 'The rest of the game.', heading: false),
];

void main() {
  test('the games, found by their moves: titles, parts, headers and the intro', () {
    final games = findBookGames(_book);
    expect(games, hasLength(2));
    final game = games.first;
    expect(game.title, 'Game 1 · Morphy – Duke Karl, Paris 1858');
    expect(game.part, 'Part 1 · Attack');
    expect(game.headers['White'], 'Morphy');
    expect(game.headers['Black'], 'Duke Karl');
    expect(game.headers['Event'], 'Paris');
    expect(game.headers['Date'], '1858.??.??');
    expect(game.intro, 'A famous game, played at the opera.');
  });

  test('the main line replayed; the prose as comments; a line in the prose as a side-line', () {
    final game = findBookGames(_book).first;
    expect(game.moves.map((m) => m.san), [
      'e4', 'e5', 'Nf3', 'd6', 'd4', 'Bg4', 'dxe5', 'Bxf3', //
      'Qxf3', 'dxe5', 'Bc4', 'Nf6', 'Qb3', 'Qe7', 'Nc3',
    ]);
    expect(game.problem, isNull);
    expect(game.moves[5].comment, contains('Black pins the knight'));
    // 3...exd4 instead of 3...Bg4.
    expect(game.moves[5].variations.single, ['exd4', 'Qxd4']);
    expect(game.moves.last.comment, 'White develops with tempo.');
  });

  test('a move that gives several legal moves stops the game, with the candidates', () {
    final game = findBookGames(_book).last;
    expect(game.moves.map((m) => m.san), ['d4', 'd5', 'Nf3', 'Nf6']);
    expect(game.problem?.ply, 4);
    expect(game.problem?.written, 'Nd2');
    expect(game.problem?.ambiguous, isTrue);
    expect(game.problem?.candidates, containsAll(['Nbd2', 'Nfd2']));
    // The book's text after the stop is kept.
    expect(game.rest, 'The rest of the game.');

    // Fixed with one of the candidates; or cut there.
    expect(resolveBookProblem(game, san: 'Nbd2').moves.last.san, 'Nbd2');
    expect(resolveBookProblem(game, san: 'Nbd2').problem, isNull);
    expect(resolveBookProblem(game, cut: true).moves, hasLength(4));
  });

  test('as PGN: headers, numbered moves, comments and side-lines', () {
    final games = findBookGames(_book);
    final pgn = bookGamePgn(games.first);
    expect(pgn, contains('[White "Morphy"]'));
    expect(pgn, contains('1. e4 e5 2. Nf3 d6 3. d4 Bg4 (3... exd4 4. Qxd4)'));
    expect(pgn, contains('{ Black pins the knight.'));
    expect(pgn, endsWith('*'));
    // Without side-lines, and the rest of a stopped game as the last comment.
    expect(bookGamePgn(games.first, sideLines: false), isNot(contains('(3...')));
    expect(bookGamePgn(games.last), contains('{ The rest of the game. }'));
  });

  test('castling written with zeros, and moves with dots', () {
    final games = findBookGames(const [
      (text: '1.e4 e5 2.Nf3 Nc6 3.Bc4 Bc5 4.0-0 Nf6', heading: false),
    ]);
    expect(games.single.moves.map((m) => m.san), [
      'e4', 'e5', 'Nf3', 'Nc6', 'Bc4', 'Bc5', 'O-O', 'Nf6', //
    ]);
  });

  test("notes made of moves don't take over the main line", () {
    final games = findBookGames(const [
      (text: 'Game 1', heading: false),
      (text: 'White Player – Black Player', heading: false),
      (text: 'Somewhere 1999', heading: false),
      (text: 'Italian Game', heading: false),
      (text: '1 e4 e5 2 Nf3 Nc6', heading: false),
      // A numbered note, and a line on its own ahead of the game's moves: side-lines.
      (text: '1) 3 d4 exd4 4 Nxd4', heading: false),
      (text: '4 Ng5 Nf6', heading: false),
      (text: '3 Bc4', heading: false),
      (text: '3...Bc5', heading: false),
      (text: '4 d3', heading: false),
    ]);
    final game = games.single;
    expect(game.title, 'Game 1 · White Player – Black Player');
    expect(game.headers['Opening'], 'Italian Game');
    expect(game.headers['Date'], '1999.??.??');
    expect(game.moves.map((m) => m.san), ['e4', 'e5', 'Nf3', 'Nc6', 'Bc4', 'Bc5', 'd3']);
    expect(game.problem, isNull);
    // The note: a side-line to 3 Bc4; the line ahead: one to 4 d3, once it was played.
    expect(game.moves[4].variations.single, ['d4', 'exd4', 'Nxd4']);
    expect(game.moves[6].variations.single, ['Ng5', 'Nf6']);
  });

  test('pieces drawn as pictures: which piece each is, learned from the moves', () {
    // The reader writes a letter per picture: here J for the queen, L the knight, M the bishop,
    // with a space before the square as such books have. Moves only one piece can make tell.
    final games = findBookGames(const [
      (text: 'Game 1 · White – Black, Somewhere 2000', heading: true),
      (text: '1 e4 e5 2 J h5 L c6 3 M c4 L f6 4 Jxf7#', heading: false),
    ]);
    expect(games.single.moves.map((m) => m.san), [
      'e4', 'e5', 'Qh5', 'Nc6', 'Bc4', 'Nf6', 'Qxf7#', //
    ]);
    expect(games.single.problem, isNull);
  });

  test("a book's misprints: dots, a capital X, an l for a 1, diagram markers", () {
    final games = findBookGames(const [
      (text: '1 e4 e5 2 Nf3 Nc6 3 Bc4 Bc5 (D)', heading: false),
      (text: '4 O-O', heading: false),
      (text: '4 . . . Nf6', heading: false),
      (text: '5 d3 d6 6 Bg5 h6 7 BXf6', heading: false),
      // Black's dots on White's move.
      (text: '7 ... Qxf6', heading: false),
      (text: '8 ... Kh1', heading: false),
      (text: '8 .. O-O', heading: false),
    ]);
    expect(games.single.moves.map((m) => m.san).skip(6), [
      'O-O', 'Nf6', 'd3', 'd6', 'Bg5', 'h6', 'Bxf6', 'Qxf6', 'Kh1', 'O-O', //
    ]);
    // "Kh1" read from "K hl".
    expect(normalizeChessText('8 K hl'), '8 K h1');
  });

  group('the text for the reader', () {
    test('each move written in the text, replayed to its position', () {
      final text = annotateBookText(_book);
      // The game's main line, across its paragraphs, in letters (the reader shows figurines).
      final mainLine = text.spans[3].where((s) => s.move != null).map((s) => s.text);
      expect(mainLine, ['e4', 'e5', 'Nf3', 'd6', 'd4', 'Bg4']);
      final g4 = text.spans[3].last.move!;
      expect(text.moves[g4].line, ['e4', 'e5', 'Nf3', 'd6', 'd4', 'Bg4']);
      expect(text.moves[g4].block, 3);
      // 4 dxe5 continues the game.
      final dxe5 = text.spans[5].firstWhere((s) => s.move != null).move!;
      expect(text.moves[dxe5].line.last, 'dxe5');
      expect(text.moves[dxe5].line, hasLength(7));
      expect(text.spans[2].single, (text: 'A famous game, played at the opera.', move: null));
    });

    test('a line in the prose: played from the game at its move number', () {
      final text = annotateBookText(_book);
      final moves = text.spans[4].where((s) => s.move != null).toList();
      expect(moves.map((s) => s.text), ['3...exd4', 'Qxd4']);
      expect(text.moves[moves.last.move!].line, ['e4', 'e5', 'Nf3', 'd6', 'd4', 'exd4', 'Qxd4']);
      // The prose around it, kept.
      expect(
        text.spans[4].map((s) => s.text).join(),
        'Black pins the knight. After 3...exd4 4 Qxd4 White is better.',
      );
    });

    test('a line of a line, and a new game from move 1', () {
      final text = annotateBookText(const [
        (text: '1 e4 e5 2 Nf3 Nc6 3 Bb5 a6', heading: false),
        (text: 'Instead 3...Nf6 4 O-O is the Berlin.', heading: false),
        (text: 'Then 4...Nxe4 is the main line.', heading: false),
        (text: '1 d4 d5 2 c4', heading: false),
      ]);
      final nxe4 = text.spans[2].firstWhere((s) => s.move != null).move!;
      expect(text.moves[nxe4].line, ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nf6', 'O-O', 'Nxe4']);
      final c4 = text.spans[3].last.move!;
      expect(text.moves[c4].line, ['d4', 'd5', 'c4']);
    });

    test('a diagram shows the position after the last move just before it', () {
      final text = annotateBookText(const [
        (text: '1 e4 e5 2 Nf3 Nc6', heading: false),
        (text: '', heading: false),
        (text: 'A long way on.', heading: false),
      ]);
      expect(text.moves[diagramMove(text, 1)!].line, ['e4', 'e5', 'Nf3', 'Nc6']);
      expect(diagramMove(text, 0), isNull);
      expect(diagramMove(text, 9, within: 4), isNull);
    });
  });
}
