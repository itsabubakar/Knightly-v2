import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';

/// How good a move was, from the engine's evaluations before and after it: the move judgements
/// of lichess (inaccuracy, mistake, blunder: from its marks on the moves), and for the others how
/// much of the mover's winning chances it lost.
enum MoveCategory() {
  /// Lost nothing measurable (under 0.5 %): the engine's choice, or as good.
  best,

  /// Lost under 2 %.
  excellent,

  /// Lost more, without being an inaccuracy.
  good,
  inaccuracy,
  mistake,
  blunder;

  /// The category of a move lichess marked with [nag] (?! 6, ? 2, ?? 4).
  static MoveCategory? fromNag(int nag) => switch (nag) {
    6 => inaccuracy,
    2 => mistake,
    4 => blunder,
    _ => null,
  };

  String get label => switch (this) {
    best => 'Best',
    excellent => 'Excellent',
    good => 'Good',
    inaccuracy => 'Inaccuracy',
    mistake => 'Mistake',
    blunder => 'Blunder',
  };

  String? get symbol => switch (this) {
    inaccuracy => '?!',
    mistake => '?',
    blunder => '??',
    _ => null,
  };

  bool get isError => this == inaccuracy || this == mistake || this == blunder;
}

/// A move of the game in the report.
typedef ReportMove = ({
  /// The index of the move in the main line (0 for the first move).
  int index,

  /// The move with its number: "9. Nxg5", "10… Kg7".
  String label,
  Side mover,
  MoveCategory category,

  /// The evaluations (in pawns, for white; null for a mate) before and after the move, and the
  /// mates.
  double? pawnsBefore,
  double? pawnsAfter,
  int? mateBefore,
  int? mateAfter,

  /// The mover's winning chances lost, in percent.
  double loss,

  /// lichess's comment on a judged move, without the judgement ("Bg3 was best.").
  String? comment,
});

/// A player's numbers in the report.
typedef ReportPlayer = ({
  Map<MoveCategory, int> counts,

  /// The mean accuracy of the moves in the opening, the middlegame and the endgame (null for a
  /// phase without moves).
  int? opening,
  int? middlegame,
  int? endgame,
});

/// The report of a game's computer analysis: each player's moves by category and accuracy by
/// phase, and the key moments (the worst errors).
typedef AnalysisReport = ({
  IList<ReportMove> moves,
  ReportPlayer white,
  ReportPlayer black,

  /// Up to 5 of the biggest errors, in the order of the game.
  IList<ReportMove> keyMoments,
});

/// The report of the main line from [root], as analysed (its moves' lichess comments carry the
/// evaluations, and their marks the judgements). Null when the main line isn't analysed.
AnalysisReport? buildAnalysisReport(ViewRoot root, {Division? division}) {
  final mainline = root.mainline.toList();
  if (mainline.isEmpty || !mainline.any((node) => _evalOf(node.lichessAnalysisComments) != null)) {
    return null;
  }

  double? winOf(({double? pawns, int? mate})? eval) => switch (eval) {
    (pawns: _, mate: final mate?) => mate > 0 ? 100.0 : 0.0,
    (pawns: final pawns?, mate: null) => winPercent((pawns * 100).round()),
    _ => null,
  };

  final moves = <ReportMove>[];
  var before = _evalOf(root.lichessAnalysisComments);
  for (final (index, node) in mainline.indexed) {
    final ply = root.position.ply + index + 1;
    final mover = ply.isOdd ? Side.white : Side.black;
    final after = _evalOf(node.lichessAnalysisComments);
    final winBefore = winOf(before);
    final winAfter = winOf(after);
    // The mover's chances lost (winning percentages are for white).
    final loss = winBefore != null && winAfter != null
        ? (mover == Side.white ? winBefore - winAfter : winAfter - winBefore).clamp(0.0, 100.0)
        : 0.0;
    final judged = node.nags?.map(MoveCategory.fromNag).nonNulls.firstOrNull;
    final category =
        judged ??
        (loss < 0.5
            ? MoveCategory.best
            : loss < 2
            ? MoveCategory.excellent
            : MoveCategory.good);
    final moveNumber = (ply + 1) ~/ 2;
    final comment = node.lichessAnalysisComments
        ?.map((c) => c.text)
        .nonNulls
        .firstOrNull
        ?.replaceFirst(RegExp(r'^(Inaccuracy|Mistake|Blunder)\.\s*'), '');
    moves.add((
      index: index,
      label: '$moveNumber${mover == Side.white ? '.' : '…'} ${node.sanMove.san}',
      mover: mover,
      category: category,
      pawnsBefore: before?.pawns,
      pawnsAfter: after?.pawns,
      mateBefore: before?.mate,
      mateAfter: after?.mate,
      loss: loss,
      comment: comment != null && comment.isNotEmpty ? comment : null,
    ));
    before = after;
  }

  ReportPlayer player(Side side) {
    final mine = moves.where((move) => move.mover == side);
    int? phaseAccuracy(bool Function(int ply) inPhase) {
      final accuracies = [
        for (final move in mine)
          if (inPhase(root.position.ply + move.index + 1)) moveAccuracy(100, 100 - move.loss),
      ];
      return accuracies.isEmpty ? null : accuracies.average.round();
    }

    final middle = division?.middlegame;
    final end = division?.endgame;
    return (
      counts: {for (final category in MoveCategory.values) category: 0}
        ..addAll(mine.groupFoldBy((move) => move.category, (int? count, _) => (count ?? 0) + 1)),
      opening: phaseAccuracy((ply) => middle == null || ply < middle),
      middlegame: middle == null
          ? null
          : phaseAccuracy((ply) => ply >= middle && (end == null || ply < end)),
      endgame: end == null ? null : phaseAccuracy((ply) => ply >= end),
    );
  }

  final errors = moves.where((move) => move.category.isError).sortedBy<num>((m) => -m.loss);
  return (
    moves: moves.lock,
    white: player(Side.white),
    black: player(Side.black),
    keyMoments: errors.take(5).sortedBy<num>((m) => m.index).lock,
  );
}

/// The evaluation in lichess's comments of a move, if any.
({double? pawns, int? mate})? _evalOf(IList<PgnComment>? comments) {
  final eval = comments?.firstWhereOrNull((c) => c.eval != null)?.eval;
  if (eval == null || (eval.pawns == null && eval.mate == null)) return null;
  return (pawns: eval.pawns, mate: eval.mate);
}
