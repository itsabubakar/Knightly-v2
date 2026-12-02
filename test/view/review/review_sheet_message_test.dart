import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/view/review/tag_move_sheet.dart';

String _label(String id) => switch (id) {
  'hanging_piece' => 'Hanging piece',
  'missed_tactic' => 'Missed tactic',
  'good_fight' => 'Good fight',
  _ => id,
};

void main() {
  const before = GameReviewState(
    tags: IListConst([(ply: 9, san: 'Nxg5', tagId: 'missed_tactic')]),
    note: '',
  );

  test('the move tags added, with their XP, and the game tags added', () {
    final after = GameReviewState(
      tags: const IListConst([
        (ply: 9, san: 'Nxg5', tagId: 'missed_tactic'),
        (ply: 9, san: 'Nxg5', tagId: 'hanging_piece'),
      ]),
      note: '',
      verdicts: ISet(const {'good_fight'}),
    );
    expect(
      reviewChangeMessage(before, after, tagLabel: _label, verdictLabel: _label),
      'Tagged Hanging piece · +5 XP · Game tagged · Good fight',
    );
  });

  test('nothing to say when nothing was added', () {
    expect(reviewChangeMessage(before, before, tagLabel: _label, verdictLabel: _label), isNull);
    // A tag removed isn't announced.
    expect(
      reviewChangeMessage(
        before,
        const GameReviewState(tags: IListConst([]), note: ''),
        tagLabel: _label,
        verdictLabel: _label,
      ),
      isNull,
    );
  });
}
