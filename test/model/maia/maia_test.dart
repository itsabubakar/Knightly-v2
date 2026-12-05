import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/model/maia/maia.dart';
import 'package:lichess_mobile/src/model/maia/maia_comparison.dart';

Position _fen(String fen) => Chess.fromSetup(Setup.parseFen(fen));

/// Maia stand-in: gives each move the probability in [moves], the rest nothing, at every rating.
class _FakeMaia(final Map<String, double> moves) implements MaiaPredictor {
  final List<List<({int self, int opponent})>> asked = [];

  @override
  Future<List<Map<String, double>>> predict(
    Position position,
    List<({int self, int opponent})> ratings,
  ) async {
    asked.add(ratings);
    return [
      for (final _ in ratings)
        {for (final move in standardLegalMoves(position)) move: moves[move] ?? 0},
    ];
  }

  @override
  Future<void> close() async {}
}

MaiaMove _move({
  required bool found,
  required double expected,
  int rating = 1500,
  IList<double>? ladder,
}) => (
  gameId: 'game0001',
  ply: 21,
  found: found,
  expected: expected,
  rating: rating,
  san: 'Qa5',
  opponent: 'Lena_K',
  playedAt: DateTime(2026, 11, 20),
  ladder: ladder,
);

/// A ladder where players find the best move 20 % of the time at 800, 5 points more each rung.
final _ladder = [for (var k = 0; k < kMaiaLadder.length; k++) 0.2 + 0.05 * k].toIList();

void main() {
  group('the encoding Maia reads', () {
    test('moves: from-square × 64 + to-square, mirrored for Black, then the promotions', () {
      expect(maiaIndexOf('e2e4', Side.white), 12 * 64 + 28);
      // 1...e5 is read as e2e4 from Black's side.
      expect(maiaIndexOf('e7e5', Side.black), 12 * 64 + 28);
      // Promotions: 4096 + (from file × 8 + to file) × 4 + queen, rook, bishop, knight.
      expect(maiaIndexOf('e7e8q', Side.white), 4096 + (4 * 8 + 4) * 4);
      expect(maiaIndexOf('e2e1q', Side.black), 4096 + (4 * 8 + 4) * 4);
      expect(maiaIndexOf('e7d8r', Side.white), 4096 + (4 * 8 + 3) * 4 + 1);
      expect(maiaIndexOf('a7a8n', Side.white), 4096 + 3);
    });

    test('the board: the side to move as White, its pieces first', () {
      final start = maiaTokens(Chess.initial);
      expect(start.where((v) => v == 1).length, 32);
      // The white pawn on e2 (square 12), channel 0; the black king on e8 (60), channel 11.
      expect(start[12 * 12 + 0], 1);
      expect(start[60 * 12 + 11], 1);

      // After 1.e4, Black to move: the board mirrored, Black's pieces first.
      final afterE4 = maiaTokens(
        _fen('rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1'),
      );
      // Black's pawn on e7 is "e2", an own pawn; White's pawn on e4 is "e5" (36), an opponent's.
      expect(afterE4[12 * 12 + 0], 1);
      expect(afterE4[36 * 12 + 6], 1);
      // Black's king on e8 is "e1" (4), an own king: channel 5.
      expect(afterE4[4 * 12 + 5], 1);
    });

    test('castling as the king moving two squares, promotions once per piece', () {
      final castle = standardLegalMoves(_fen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
      expect(castle, containsAll(['e1g1', 'e1c1']));
      expect(castle, isNot(contains('e1h1')));
      final promote = standardLegalMoves(_fen('7k/4P3/8/8/8/8/8/K7 w - - 0 1'));
      expect(promote, containsAll(['e7e8q', 'e7e8r', 'e7e8b', 'e7e8n']));
      expect(promote, isNot(contains('e7e8')));
    });

    test('the probabilities: legal moves only, adding up to 1', () {
      final logits = List<double>.filled(kMaiaMoves, 0)
        ..[maiaIndexOf('e2e4', Side.white)] = 3
        // An illegal move's score is left out.
        ..[maiaIndexOf('e2e5', Side.white)] = 50;
      final probabilities = maiaProbabilities(Chess.initial, logits);
      expect(probabilities.length, 20);
      expect(probabilities.values.reduce((a, b) => a + b), closeTo(1, 1e-9));
      expect(probabilities.entries.reduce((a, b) => a.value > b.value ? a : b).key, 'e2e4');
    });
  });

  group('the comparison', () {
    test(
      "each of the user's moves: the best move found or not, and how likely at their rating",
      () async {
        final game = (
          id: 'game0001',
          sans: ['e4', 'e5', 'Nf3', 'Nc6'],
          side: Side.white,
          rating: 2700,
          opponentRating: 1480,
          opponent: 'Lena_K',
          playedAt: DateTime(2026, 11, 20),
        );
        PositionEval best(String uci) => (cp: 20, mate: null, pv: [uci]);
        final maia = _FakeMaia({'e2e4': 0.6, 'b1c3': 0.1, 'g1f3': 0.5});
        final moves = await compareGame(game, [
          best('e2e4'),
          best('e7e5'),
          best('b1c3'),
          best('b8c6'),
        ], maia);

        // Only White's moves, the user's.
        expect(moves.map((m) => (m.ply, m.found, m.expected)), [(1, true, 0.6), (3, false, 0.1)]);
        // One run a position: the user's ratings, then the ladder.
        expect(maia.asked.first.first, (self: 2700, opponent: 1480));
        expect(maia.asked.first.skip(1).map((r) => r.self), kMaiaLadder);
        expect(moves.first.rating, kMaiaMaxRating);
        // The best move's chance at each rung of the ladder.
        expect(moves.first.ladder, hasLength(kMaiaLadder.length));
      },
    );

    test('the month: the edge over players at your rating, and the hardest positions solved', () {
      final month = MaiaMonth(
        moves: [
          for (var i = 0; i < 10; i++) _move(found: true, expected: 0.5),
          for (var i = 0; i < 9; i++) _move(found: false, expected: 0.5),
          _move(found: true, expected: 0.1),
        ].toIList(),
        analysedGames: 3,
        comparedGames: 2,
      );
      expect(month.enough, isTrue);
      // Found 11 of 20 (55 %), expected 48 % on average: 7 points.
      expect(month.edge, 7);
      expect(month.rating, 1500);
      expect(month.hardestSolved.single.expected, 0.1);
      expect(month.gamesToCompare, 1);

      final october = MaiaMonth(
        moves: [for (var i = 0; i < 20; i++) _move(found: i < 9, expected: 0.4)].toIList(),
        analysedGames: 2,
        comparedGames: 2,
      );
      expect(
        maiaHeadline(month, previous: october, previousName: 'October'),
        'You found the best move 7 points more often than players rated about 1500 do in the same '
        'positions, up from 5 in October.',
      );
    });

    test("the games read from lichess's export: the user's side and both ratings", () {
      final game = maiaGameFromJson({
        'id': 'game0001',
        'variant': 'standard',
        'createdAt': 1764000000000,
        'lastMoveAt': 1764000600000,
        'moves': 'e4 e5 Nf3',
        'players': {
          'white': {
            'user': {'id': 'lena_k', 'name': 'Lena_K'},
            'rating': 1480,
          },
          'black': {
            'user': {'id': 'testuser', 'name': 'testUser'},
            'rating': 1510,
          },
        },
      }, 'testuser');
      expect(game?.side, Side.black);
      expect((game?.rating, game?.opponentRating, game?.opponent), (1510, 1480, 'Lena_K'));
      expect(game?.sans, ['e4', 'e5', 'Nf3']);
      // A variant: left out.
      expect(maiaGameFromJson({'variant': 'chess960'}, 'testuser'), isNull);
    });
  });

  group('the move level', () {
    test('the rating whose players find the best move as often as the user', () {
      // Found 40 % of the time: the ladder reaches 40 % at 1600 (0.2 + 0.05 × 4).
      final moves = [
        for (var i = 0; i < 100; i++) _move(found: i < 40, expected: 0.3, ladder: _ladder),
      ];
      expect(moveLevelOf(moves), (rating: 1600, below: false, above: false));
      // Between two rungs: 42.5 % is halfway from 1600 to 1800.
      final between = [
        for (var i = 0; i < 200; i++) _move(found: i < 85, expected: 0.3, ladder: _ladder),
      ];
      expect(moveLevelOf(between)?.rating, 1700);
    });

    test('below and above the ladder; too few moves; moves without a ladder left out', () {
      List<MaiaMove> found(int n) => [
        for (var i = 0; i < 100; i++) _move(found: i < n, expected: 0.3, ladder: _ladder),
      ];
      expect(moveLevelOf(found(10)), (rating: 800, below: true, above: false));
      expect(moveLevelOf(found(90)), (rating: 2400, below: false, above: true));
      expect(moveLevelOf(found(40).take(99)), isNull);
      expect(moveLevelOf([...found(40), _move(found: false, expected: 0.3)])?.rating, 1600);
    });

    test('in words, with the month before', () {
      expect(
        moveLevelSentence(
          (rating: 1620, below: false, above: false),
          previous: (rating: 1550, below: false, above: false),
          previousName: 'October',
        ),
        'In your positions, you found the best move as often as a player rated about 1620 would, '
        'up from 1550 in October.',
      );
      expect(moveLevelLabel((rating: 2400, below: false, above: true)), '2400 or more');
    });
  });
}
