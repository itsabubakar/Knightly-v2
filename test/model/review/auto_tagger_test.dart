import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/review/auto_tagger.dart';

/// The facts of the move [played] in [fen], with the engine's [best] and [reply] lines.
MistakeFacts _facts(
  String fen,
  String played, {
  List<String> best = const [],
  List<String> reply = const [],
  bool mates = false,
  int ply = 40,
  Duration? clockLeft,
  Duration? initialTime,
}) => (
  before: Chess.fromSetup(Setup.parseFen(fen)),
  played: Move.parse(played)!,
  bestLine: best,
  replyLine: reply,
  bestMates: mates,
  ply: ply,
  clockLeft: clockLeft,
  initialTime: initialTime,
);

final _all = kAutoTagIds.toSet();

void main() {
  test('a piece left undefended and taken: Hanging piece', () {
    // 3. Nxe5?? Nxe5: the knight on e5 has no defender.
    final tags = autoTagsOf(
      _facts(
        'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3',
        'f3e5',
        best: ['b1c3'],
        reply: ['c6e5', 'd2d4', 'e5c6'],
        ply: 4,
      ),
      enabled: _all,
    );
    expect(tags.map((tag) => tag.tagId), ['hanging_piece']);
    expect(tags.single.reason, 'The knight on e5 was left undefended');
  });

  test('a fork missed: Missed tactic, named', () {
    // Nb5 forks the queen on d6 and the rook on c7; the king moved instead.
    final tags = autoTagsOf(
      _facts('4k3/2r5/3q4/8/8/2N5/8/4K3 w - - 0 1', 'e1e2', best: ['c3b5', 'd6d5', 'b5c7']),
      enabled: _all,
    );
    expect(tags.single.tagId, 'missed_tactic');
    expect(tags.single.theme, TacticTheme.fork);
    expect(tags.single.reason, 'Nb5 forks the queen on d6 and the rook on c7');
  });

  test('a mate on the back rank missed', () {
    final tags = autoTagsOf(
      _facts('6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1', 'g1f1', best: ['d1d8'], mates: true),
      enabled: _all,
    );
    expect(tags.single.tagId, 'missed_tactic');
    expect(tags.single.theme, TacticTheme.backRankMate);
  });

  test('no material in it: by the phase of the game', () {
    final opening = autoTagsOf(
      _facts(kInitialFEN, 'a2a3', best: ['e2e4'], reply: ['e7e5'], ply: 4),
      enabled: _all,
    );
    expect(opening.single.tagId, 'opening_mistake');
    expect(opening.single.reason, 'Move 3, in the opening');

    final middlegame = autoTagsOf(
      _facts(kInitialFEN, 'a2a3', best: ['e2e4'], reply: ['e7e5'], ply: 40),
      enabled: _all,
    );
    expect(middlegame.single.tagId, 'positional_error');
  });

  test('a low clock adds Time trouble', () {
    final tags = autoTagsOf(
      _facts(
        '4k3/2r5/3q4/8/8/2N5/8/4K3 w - - 0 1',
        'e1e2',
        best: ['c3b5', 'd6d5', 'b5c7'],
        clockLeft: const Duration(seconds: 7),
        initialTime: const Duration(minutes: 5),
      ),
      enabled: _all,
    );
    expect(tags.map((tag) => tag.tagId), ['missed_tactic', 'time_trouble']);
    expect(tags.last.reason, '0:07 left on the clock');

    // 40 seconds of a 10 minute game is under a tenth of it.
    final share = autoTagsOf(
      _facts(
        kInitialFEN,
        'a2a3',
        ply: 40,
        clockLeft: const Duration(seconds: 40),
        initialTime: const Duration(minutes: 10),
      ),
      enabled: _all,
    );
    expect(share.map((tag) => tag.tagId), contains('time_trouble'));
  });

  test("a tag turned off leaves the move to the user, it doesn't fall to the next one", () {
    final tags = autoTagsOf(
      _facts(
        '4k3/2r5/3q4/8/8/2N5/8/4K3 w - - 0 1',
        'e1e2',
        best: ['c3b5', 'd6d5', 'b5c7'],
        clockLeft: const Duration(seconds: 7),
      ),
      enabled: _all.difference({'missed_tactic'}),
    );
    expect(tags.map((tag) => tag.tagId), ['time_trouble']);
  });
}
