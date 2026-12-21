import 'package:dartchess/dartchess.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';

/// Knightly's tagging of the user's mistakes, for those who let it tag their games: the rules that
/// read a mistake's position, the engine's lines and the clock, and say which tag fits and why.
///
/// The tactical themes (fork, pin, skewer, mate...) follow the ideas of lichess's puzzle tagger
/// (lichess-puzzler, `tagger/cook.py`, AGPL-3.0): the same patterns, looked for on the engine's
/// line instead of a puzzle's solution.

/// The starter tags Knightly can put on a move, in the order they're tried: the first that fits is
/// the move's tag, and [kTimeTroubleTag] is added when the clock was low.
const kAutoTagIds = [
  'hanging_piece',
  'missed_tactic',
  'calculation_error',
  'opening_mistake',
  'endgame_technique',
  'positional_error',
  kTimeTroubleTag,
];

const kTimeTroubleTag = 'time_trouble';

/// Below this, a move was made in time trouble; or below [kTimeTroubleShare] of the starting time.
const kTimeTroubleLeft = Duration(seconds: 10);
const kTimeTroubleShare = 0.1;

/// How much material (in pawns) a line must win or lose to count: a minor piece for a pawn.
const kMaterialSwing = 2;

/// How far into a line material is counted, in plies.
const kLinePlies = 6;

/// A tactic named in a tag: "Missed tactic · fork".
enum TacticTheme(final String label) {
  fork('Fork'),
  pin('Pin'),
  skewer('Skewer'),
  mate('Mate'),
  backRankMate('Back rank mate'),
  freePiece('Free piece'),
}

/// A tag Knightly puts on a move: [tagId], the [theme] of a missed tactic, and why, in one line.
typedef AutoTag = ({String tagId, TacticTheme? theme, String reason});

/// What's known of a mistake to tag it: the position before it ([before], the user to move), the
/// move [played], the engine's best line there ([bestLine], UCI, the user's move first), its best
/// line after the move played ([replyLine], the opponent's move first), whether the best line mates
/// ([bestMates]), the [ply] of the move (the number of moves before it), and the clock: the time left after the move ([clockLeft])
/// and at the start ([initialTime]), null when unknown.
typedef MistakeFacts = ({
  Position before,
  Move played,
  List<String> bestLine,
  List<String> replyLine,
  bool bestMates,
  int ply,
  Duration? clockLeft,
  Duration? initialTime,
});

/// The tags of a mistake: its main tag (the first of [kAutoTagIds] that fits) and Time trouble when
/// the clock was low, each only if [enabled]. A main tag turned off leaves the move to the user,
/// rather than giving it the next tag down, which would be wrong.
List<AutoTag> autoTagsOf(MistakeFacts facts, {required Set<String> enabled}) {
  final main = _mainTag(facts);
  final timeTrouble = _timeTrouble(facts);
  return [
    if (enabled.contains(main.tagId)) main,
    if (timeTrouble != null && enabled.contains(kTimeTroubleTag)) timeTrouble,
  ];
}

AutoTag _mainTag(MistakeFacts facts) {
  final me = facts.before.turn;
  final after = facts.before.play(facts.played);
  final playedSan = facts.before.makeSan(facts.played).$2;

  // Hanging piece: the opponent's best answer takes, for free, a piece left undefended.
  final reply = _move(after, facts.replyLine.firstOrNull);
  if (reply is NormalMove) {
    final taken = after.board.pieceAt(reply.to);
    if (taken != null &&
        taken.color == me &&
        taken.role != Role.pawn &&
        after.board.attacksTo(reply.to, me).isEmpty &&
        -_lineMaterial(after, facts.replyLine, me) >= kMaterialSwing) {
      return (
        tagId: 'hanging_piece',
        theme: null,
        reason: 'The ${_name(taken.role)} on ${reply.to.name} was left undefended',
      );
    }
  }

  // Missed tactic: the best line mates or wins material.
  final best = _move(facts.before, facts.bestLine.firstOrNull);
  if (best != null &&
      (facts.bestMates || _lineMaterial(facts.before, facts.bestLine, me) >= kMaterialSwing)) {
    final bestSan = facts.before.makeSan(best).$2;
    final (theme, reason) = _tactic(facts.before, facts.bestLine, bestSan, facts.bestMates);
    return (tagId: 'missed_tactic', theme: theme, reason: reason);
  }

  // Calculation error: a forcing move (a capture or a check) that loses material a few moves on.
  final forcing = facts.before.board.pieceAt(_to(facts.played)) != null || after.isCheck;
  if (forcing && -_lineMaterial(after, facts.replyLine, me) >= kMaterialSwing) {
    final refutation = reply == null ? null : after.makeSan(reply).$2;
    return (
      tagId: 'calculation_error',
      theme: null,
      reason: refutation == null ? "$playedSan didn't work" : '$playedSan fails to $refutation',
    );
  }

  // The phase, by the move number (as Insights counts it) or the material left.
  final moveNumber = facts.ply ~/ 2 + 1;
  final phase = phaseOfPly(facts.ply + 1);
  if (phase == GamePhase.opening) {
    return (tagId: 'opening_mistake', theme: null, reason: 'Move $moveNumber, in the opening');
  }
  if (phase == GamePhase.endgame || _isEndgame(facts.before.board)) {
    return (tagId: 'endgame_technique', theme: null, reason: 'Move $moveNumber, in the endgame');
  }
  return (
    tagId: 'positional_error',
    theme: null,
    reason: 'No material lost soon after: the position got worse',
  );
}

AutoTag? _timeTrouble(MistakeFacts facts) {
  final left = facts.clockLeft;
  if (left == null) return null;
  final initial = facts.initialTime;
  final low =
      left < kTimeTroubleLeft ||
      (initial != null && initial > Duration.zero && left < initial * kTimeTroubleShare);
  if (!low) return null;
  return (tagId: kTimeTroubleTag, theme: null, reason: '${_clock(left)} left on the clock');
}

/// "0:09", "1:30".
String _clock(Duration left) {
  final seconds = left.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The theme of the tactic of [line] (the user's best line from [position]), and the reason.
(TacticTheme?, String) _tactic(Position position, List<String> line, String bestSan, bool mates) {
  final me = position.turn;
  if (mates) {
    final end = _playLine(position, line);
    if (end.isCheckmate) {
      final king = end.board.kingOf(end.turn);
      final backRank = me == Side.white ? Rank.eighth : Rank.first;
      final mover = _lastMover(position, line);
      if (king != null && king.rank == backRank && (mover == Role.rook || mover == Role.queen)) {
        return (TacticTheme.backRankMate, '$bestSan led to a back rank mate');
      }
    }
    return (TacticTheme.mate, '$bestSan led to mate');
  }

  // The first two of the user's moves in the line.
  var current = position;
  for (var i = 0; i < line.length && i < 4; i++) {
    final move = _move(current, line[i]);
    if (move == null) break;
    if (current.turn == me && move is NormalMove) {
      final san = current.makeSan(move).$2;
      final taken = current.board.pieceAt(move.to);
      final next = current.play(move);
      // A free piece: the first move takes a piece nothing defends.
      if (i == 0 &&
          taken != null &&
          taken.role != Role.pawn &&
          current.board.attacksTo(move.to, me.opposite).isEmpty) {
        return (TacticTheme.freePiece, '$san won the ${_name(taken.role)} for free');
      }
      final fork = _forked(next, move.to, me);
      if (fork != null) return (TacticTheme.fork, '$san forks $fork');
      final pin = _pinned(next, move.to, me);
      if (pin != null) return (pin.$1, '$san ${pin.$2}');
    }
    current = current.play(move);
  }
  return (null, '$bestSan won material');
}

/// What the piece on [square] (just moved there by [me]) forks in [position]: two or more pieces
/// worth more than it or undefended (the king included), as "the queen on d6 and the rook on c7".
String? _forked(Position position, Square square, Side me) {
  final board = position.board;
  final piece = board.pieceAt(square);
  if (piece == null) return null;
  // A forking piece that can just be taken for free forks nothing.
  if (board.attacksTo(square, me.opposite).isNotEmpty && board.attacksTo(square, me).isEmpty) {
    return null;
  }
  final targets = [
    for (final target in attacks(piece, square, board.occupied).squares)
      if (board.pieceAt(target) case final victim?
          when victim.color != me &&
              victim.role != Role.pawn &&
              (victim.role == Role.king ||
                  _value(victim.role) > _value(piece.role) ||
                  board.attacksTo(target, me.opposite).isEmpty))
        (target, victim.role),
  ];
  if (targets.length < 2) return null;
  // The king first, then by value.
  targets.sort((a, b) => _value(b.$2, king: 100).compareTo(_value(a.$2, king: 100)));
  String nameOf((Square, Role) target) =>
      target.$2 == Role.king ? 'the king' : 'the ${_name(target.$2)} on ${target.$1.name}';
  return '${nameOf(targets[0])} and ${nameOf(targets[1])}';
}

/// A pin or a skewer by the slider on [square] (just moved there by [me]) in [position]: a piece
/// attacked with a more valuable one (the king included) behind it on the line is pinned; a more
/// valuable piece attacked with another behind it is skewered.
(TacticTheme, String)? _pinned(Position position, Square square, Side me) {
  final board = position.board;
  final piece = board.pieceAt(square);
  if (piece == null ||
      !(piece.role == Role.bishop || piece.role == Role.rook || piece.role == Role.queen)) {
    return null;
  }
  final seen = attacks(piece, square, board.occupied);
  for (final front in seen.squares) {
    final first = board.pieceAt(front);
    if (first == null || first.color == me) continue;
    // The next piece on the line, behind the first: seen once the first is out of the way.
    final behind = attacks(
      piece,
      square,
      board.occupied.withoutSquare(front),
    ).diff(seen).intersect(ray(square, front)).intersect(board.occupied);
    for (final back in behind.squares) {
      final second = board.pieceAt(back)!;
      if (second.color == me) continue;
      final frontValue = _value(first.role, king: 100);
      final backValue = _value(second.role, king: 100);
      if (backValue > frontValue && first.role != Role.pawn) {
        return (
          TacticTheme.pin,
          'pins the ${_name(first.role)} on ${front.name} to the ${_name(second.role)}',
        );
      }
      if (frontValue > backValue && second.role != Role.pawn) {
        return (
          TacticTheme.skewer,
          'skewers the ${_name(first.role)} and the ${_name(second.role)} on ${back.name}',
        );
      }
    }
  }
  return null;
}

/// The material won (in pawns, for [me]) along [line] from [position]: counted after the last ply
/// of the first [kLinePlies] that ends a capture sequence (so a capture isn't counted without its
/// recapture).
int _lineMaterial(Position position, List<String> line, Side me) {
  final start = _material(position.board, me);
  var current = position;
  var settled = start;
  for (var i = 0; i < line.length && i < kLinePlies; i++) {
    final move = _move(current, line[i]);
    if (move == null) break;
    current = current.play(move);
    final next = i + 1 < line.length ? _move(current, line[i + 1]) : null;
    // A position counts when the next move isn't a recapture on the same square.
    final recaptures = next is NormalMove && move is NormalMove && next.to == move.to;
    if (!recaptures) settled = _material(current.board, me);
  }
  return settled - start;
}

/// [position] after the legal moves of [line].
Position _playLine(Position position, List<String> line) {
  var current = position;
  for (final uci in line) {
    final move = _move(current, uci);
    if (move == null) break;
    current = current.play(move);
  }
  return current;
}

/// The role of the piece that made the last move of [line] from [position].
Role? _lastMover(Position position, List<String> line) {
  var current = position;
  Role? role;
  for (final uci in line) {
    final move = _move(current, uci);
    if (move is! NormalMove) break;
    role = move.promotion ?? current.board.pieceAt(move.from)?.role;
    current = current.play(move);
  }
  return role;
}

/// The move [uci] in [position], if legal.
Move? _move(Position position, String? uci) {
  if (uci == null) return null;
  final move = Move.parse(uci);
  return move != null && position.isLegal(move) ? move : null;
}

Square _to(Move move) => switch (move) {
  NormalMove(:final to) => to,
  DropMove(:final to) => to,
};

/// [me]'s material less the opponent's, in pawns.
int _material(Board board, Side me) {
  var total = 0;
  for (final role in Role.values) {
    total +=
        _value(role) * (board.piecesOf(me, role).size - board.piecesOf(me.opposite, role).size);
  }
  return total;
}

/// Little material left: no queens and at most a rook and a minor piece each, or less.
bool _isEndgame(Board board) {
  var pieces = 0;
  for (final role in [Role.knight, Role.bishop, Role.rook, Role.queen]) {
    pieces += _value(role) * board.byRole(role).size;
  }
  return pieces <= 16;
}

int _value(Role role, {int king = 0}) => switch (role) {
  Role.pawn => 1,
  Role.knight => 3,
  Role.bishop => 3,
  Role.rook => 5,
  Role.queen => 9,
  Role.king => king,
};

String _name(Role role) => switch (role) {
  Role.pawn => 'pawn',
  Role.knight => 'knight',
  Role.bishop => 'bishop',
  Role.rook => 'rook',
  Role.queen => 'queen',
  Role.king => 'king',
};
