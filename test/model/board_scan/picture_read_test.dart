import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/board_scan/picture_read.dart';

void main() {
  test('turned round: the placement, the side at the bottom and the squares to check', () {
    final read = (
      placement: '6k1/5ppp/8/8/8/8/5PPP/R5K1',
      bottom: Side.white,
      unsure: {'a1': 0.5, 'h8': 0.6}.lock,
      byPhotoReader: false,
    );
    final turned = turnedRound(read);
    expect(turned.placement, '1K5R/PPP5/8/8/8/8/ppp5/1k6');
    expect(turned.bottom, Side.black);
    expect(turned.unsure, {'h8': 0.5, 'a1': 0.6}.lock);
    expect(turnedRound(turned), read);
  });

  test('castling, from the kings and rooks on their squares', () {
    expect(castlingLine('r3k2r/8/8/8/8/8/8/R3K2R'), 'both sides can');
    expect(castlingLine('4k3/8/8/8/8/8/8/R3K3'), 'White can');
    expect(castlingLine('r3k3/8/8/8/8/8/8/4K3'), 'Black can');
    expect(castlingLine('6k1/8/8/8/8/8/8/R5K1'), 'none');
  });
}
