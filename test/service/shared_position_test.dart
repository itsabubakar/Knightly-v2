import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/shared_pgn_service.dart';

void main() {
  group('sharedPosition', () {
    test('a Chess Tempo problem shared as text', () {
      const text = '''
[Result "*"]
[Event "CT Problem"]
[Site "Chesstempo.com"]
[Date "????.??.??"]
[Round "-"]
[White "player"]
[Black "30541273"]
[SetUp "1"]
[FEN "2r1k2r/1b2bpp1/p2pp2p/8/1qn1PPn1/1NN2B2/1PP1Q2P/2KRB1R1 b k - 0 0"]

*
''';
      final shared = sharedPosition(text);
      expect(shared, isNotNull);
      expect(shared!.source, PuzzleSource.chessTempo);
      expect(shared.position.board.pieceAt(.e8)?.role.name, 'king');
      expect(shared.position.turn.name, 'black');
    });

    test('a bare FEN', () {
      final shared = sharedPosition(
        '  rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1\n',
      );
      expect(shared, isNotNull);
      expect(shared!.source, isNull);
    });

    test('a problem shared with its solution keeps its first move', () {
      final shared = sharedPosition(
        '[SetUp "1"]\n[FEN "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1"]\n\n1. Ra8# *',
      );
      expect(shared, isNotNull);
      expect(shared!.answer?.uci, 'a1a8');
    });

    test("Chess Tempo: the first move is the opponent's, then the line to play out", () {
      const before = '6k1/5ppp/8/8/8/8/5PPP/RR4K1 b - - 0 1';
      final shared = sharedPosition(
        '[Site "Chesstempo.com"]\n[SetUp "1"]\n[FEN "$before"]\n\n1... h6 2. Ra8+ Kh7 3. Rbb8 *',
      );
      expect(shared, isNotNull);
      expect(shared!.source, PuzzleSource.chessTempo);
      expect(shared.setup, (fen: before, move: 'h7h6'));
      expect(shared.position.turn.name, 'white');
      expect(shared.position.board.pieceAt(.h6)?.role.name, 'pawn');
      expect(shared.answer?.uci, 'a1a8');
      expect(shared.line.toList(), ['g8h7', 'b1b8']);
    });

    test('Chess Tempo: the whole solution in a variation of the main line', () {
      const text = '''
[Result "*"]
[Event "CT Problem"]
[Site "Chesstempo.com"]
[Date "????.??.??"]
[Round "-"]
[White "173779170"]
[Black "player"]
[SetUp "1"]
[FEN "6k1/4R3/6p1/4K1rp/2p1P3/2P2P2/8/8 w - - 0 1"]

1.Kf6 Rg3 ( 1...Rg3 {[%eval 0,20]} 2.f4 h4 3.Rd7 h3 4.Rd8+ Kh7 5.Rd7+ Kh6 6.Rd8 Kh7 ) *
''';
      final shared = sharedPosition(text);
      expect(shared, isNotNull);
      expect(shared!.setup?.move, 'e5f6');
      expect(shared.position.turn.name, 'black');
      expect(shared.answer?.uci, 'g5g3');
      expect(shared.line.toList(), [
        'f3f4',
        'h5h4',
        'e7d7',
        'h4h3',
        'd7d8',
        'g8h7',
        'd8d7',
        'h7h6',
        'd7d8',
        'h6h7',
      ]);
    });

    test('Chess Tempo: the solution in a variation of a later main line move', () {
      const text = '''
[Result "*"]
[Event "CT Problem"]
[Site "Chesstempo.com"]
[White "115691"]
[Black "player"]
[SetUp "1"]
[FEN "r5k1/4qpp1/1p2p2p/3b1n1P/8/b2BP2N/1B3PP1/2RQ2K1 w - - 0 1"]

1.Bxa3 Qxa3 2.Bxf5 exf5 ( 2...exf5 3.Rc7 Bb3 4.Qd7 Qa1+ 5.Kh2 Qf6 6.Rc8+ Rxc8 7.Qxc8+ Kh7 8.Nf4 b5 9.Kg1 Qa1+ ) *
''';
      final shared = sharedPosition(text);
      expect(shared, isNotNull);
      expect(shared!.setup?.move, 'b2a3');
      expect(shared.answer?.uci, 'e7a3');
      // 2.Bxf5 exf5, then the variation to 9...Qa1+: the user's move last.
      expect(shared.line.length, 16);
      expect(shared.line.first, 'd3f5');
      expect(shared.line.last, 'f6a1');
    });

    test('moves not legal from the FEN: not a problem', () {
      expect(
        sharedPosition('[SetUp "1"]\n[FEN "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1"]\n\n1. e4 *'),
        isNull,
      );
    });

    test('a game with moves is not one position', () {
      expect(sharedPosition('[Event "x"]\n\n1. e4 e5 *'), isNull);
    });

    test('other text', () {
      expect(sharedPosition('hello there'), isNull);
      expect(sharedPosition('https://example.com'), isNull);
    });
  });
}
