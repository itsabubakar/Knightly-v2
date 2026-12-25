import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/correspondence/correspondence_premoves.dart';

import '../../test_container.dart';
import '../auth/fake_auth_storage.dart';

/// The position after [moves] from the start.
Position _after(List<String> moves) =>
    moves.fold(Chess.initial, (position, uci) => position.play(Move.parse(uci)!));

void main() {
  // White's premoves after 1. e4 e5 2. Nf3 Nc6 3. Bc4, Black to play: if 3...Nf6, 4. d4 (then
  // if 4...exd4, 5. O-O); if 3...Bc5, 4. c3.
  final saved = (
    fen: _after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4']).fen,
    lines: IList([
      IList(const ['g8f6', 'd2d4', 'e5d4', 'e1g1']),
      IList(const ['f8c5', 'c2c3']),
    ]),
  );

  test("the opponent's move is in a line: the reply, and that line's rest kept", () {
    final now = _after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'g8f6']);
    final premove = premoveFor(saved, board: now.board.fen, turn: now.turn)!;
    expect(premove.reply.uci, 'd2d4');
    expect(premove.theirMove, '3…Nf6');
    expect(premove.replyMove, '4. d4');
    // The other line can't happen now; this one's rest waits for the next move.
    expect(premove.rest!.lines, [
      ['e5d4', 'e1g1'],
    ]);
    expect(premove.rest!.fen, now.play(Move.parse('d2d4')!).fen);
  });

  test("the opponent's move isn't in a line: nothing to play, and the move in words", () {
    final now = _after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'h7h6']);
    expect(premoveFor(saved, board: now.board.fen, turn: now.turn), isNull);
    expect(opponentMoveFrom(saved, Move.parse('h7h6')!), '3…h6');
  });

  test('the last move of a line: played, nothing left', () {
    final now = _after(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'f8c5']);
    final premove = premoveFor(saved, board: now.board.fen, turn: now.turn)!;
    expect(premove.reply.uci, 'c2c3');
    expect(premove.rest, isNull);
  });

  test('saved on the phone, read back, and removed', () async {
    final container = await makeContainer(authUser: fakeAuthUser);
    final db = await container.read(knightlyDatabaseProvider.future);
    const id = GameId('abcdefgh');

    await savePremoves(db, id, saved);
    final read = await readPremoves(db, id);
    expect(read?.fen, saved.fen);
    expect(read?.lines, saved.lines);

    await savePremoves(db, id, null);
    expect(await readPremoves(db, id), isNull);
  });
}
