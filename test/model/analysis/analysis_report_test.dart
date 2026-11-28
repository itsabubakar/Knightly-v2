import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_report.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/node.dart';

/// A game as lichess's analysis exports it: an evaluation after each move, a mark (and a comment)
/// on the judged ones.
const _pgn = '''
1. e4 { [%eval 0.3] } 1... e5 { [%eval 0.3] } 2. Qh5?! { [%eval -0.4] } { Inaccuracy. Nf3 was best. }
2... Nc6 { [%eval -0.4] } 3. Bc4 { [%eval -0.4] } 3... Nf6?? { [%eval #1] } { Blunder. g6 was best. }
4. Qxf7# *
''';

void main() {
  final root = Root.fromPgnGame(PgnGame.parsePgn(_pgn), isLichessAnalysis: true).view;

  test('a judged move keeps its judgement; the others go by what they lost', () {
    final report = buildAnalysisReport(root)!;
    final categories = report.moves.map((move) => move.category).toList();

    expect(categories[0], MoveCategory.best); // 1. e4: nothing lost
    expect(categories[2], MoveCategory.inaccuracy); // 2. Qh5?!
    expect(categories[5], MoveCategory.blunder); // 3… Nf6??
    expect(report.white.counts[MoveCategory.inaccuracy], 1);
    expect(report.black.counts[MoveCategory.blunder], 1);
    expect(report.black.counts[MoveCategory.inaccuracy], 0);
  });

  test('the key moments: the errors, biggest first, then in the order of the game', () {
    final report = buildAnalysisReport(root)!;
    expect(report.keyMoments.map((move) => move.label), ['2. Qh5', '3… Nf6']);
    // lichess's comment, without the judgement.
    expect(report.keyMoments.first.comment, 'Nf3 was best.');
  });

  test('the accuracy by phase, from where the middlegame starts', () {
    final report = buildAnalysisReport(root, division: const Division(middlegame: 5))!;
    // White's moves before ply 5 (1. e4, 2. Qh5): the opening; 3. Bc4 the middlegame.
    expect(report.white.opening, isNotNull);
    expect(report.white.middlegame, isNotNull);
    expect(report.white.endgame, isNull);
  });

  test('no report for a game without analysis', () {
    final plain = Root.fromPgnGame(PgnGame.parsePgn('1. e4 e5 *')).view;
    expect(buildAnalysisReport(plain), isNull);
  });
}
