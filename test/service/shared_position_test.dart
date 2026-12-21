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
