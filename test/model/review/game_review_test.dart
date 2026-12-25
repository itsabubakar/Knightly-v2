import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/verdict_tags.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../../test_helpers.dart';
import '../auth/fake_auth_storage.dart';

const _gameId = GameId('abcd1234');

final ReviewedGameInfo _info = (
  gameId: _gameId,
  opponent: 'Bob',
  playedAt: DateTime(2026, 11, 15),
  orientation: Side.white,
  plies: null,
);

/// A signed in container with no lichess activity, its progression loaded.
Future<ProviderContainer> _container() async {
  final container = await makeContainer(
    authUser: fakeAuthUser,
    overrides: {
      httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
        (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
      ),
    },
  );
  await container.read(progressionProvider.future);
  return container;
}

/// Puts Knightly's tag [tagId] on the move at [ply], as auto tagging does.
Future<void> _autoTag(ProviderContainer container, int ply, String tagId) async {
  final db = await container.read(knightlyDatabaseProvider.future);
  await db.insert('game_review', {
    'gameId': _gameId.value,
    'userId': fakeAuthUser.user.id.value,
    'opponent': 'Bob',
    'playedAt': DateTime(2026, 11, 15).millisecondsSinceEpoch,
    'orientation': 'white',
    'note': '',
    'updatedAt': 0,
  });
  await db.insert('move_tag', {
    'gameId': _gameId.value,
    'userId': fakeAuthUser.user.id.value,
    'ply': ply,
    'san': 'Nxe5',
    'tag': tagId,
    'createdAt': 0,
    'auto': 1,
    'theme': null,
    'reason': 'The knight on e5 was left undefended',
  });
}

void main() {
  test("Knightly's tags earn no XP; changing them makes them the user's, with theirs", () async {
    final container = await _container();
    container.listen(gameReviewProvider(_gameId), (_, _) {});
    container.listen(reviewedGamesProvider, (_, _) {});
    await _autoTag(container, 27, 'hanging_piece');
    container.invalidate(gameReviewProvider(_gameId));
    final state = await container.read(gameReviewProvider(_gameId).future);
    expect(state.tagsAt(27), {'hanging_piece'});
    expect(state.autoAt(27, 'hanging_piece')?.reason, 'The knight on e5 was left undefended');
    await container.read(progressionProvider.notifier).recalculate();
    // No XP, and no "Honest Mirror": the user tagged nothing.
    expect(container.read(progressionProvider).value!.totalXp, 0);

    // The user adds Time trouble: Knightly's Hanging piece is kept as theirs.
    await container
        .read(gameReviewProvider(_gameId).notifier)
        .toggleTag(ply: 27, san: 'Nxe5', tagId: 'time_trouble', info: _info);
    final after = await container.read(gameReviewProvider(_gameId).future);
    expect(after.tagsAt(27), {'hanging_piece', 'time_trouble'});
    expect(after.autoAt(27, 'hanging_piece'), isNull);
    // 5 XP each, and 15 for the first mistake tagged.
    expect(container.read(progressionProvider).value!.totalXp, kMoveTaggedXp * 2 + 15);
  });

  test('tagging a move earns XP, untagging takes it back', () async {
    final container = await _container();
    // Kept alive like the tag sheet does by watching it.
    container.listen(gameReviewProvider(_gameId), (_, _) {});
    container.listen(reviewedGamesProvider, (_, _) {});
    final review = container.read(gameReviewProvider(_gameId).notifier);
    await container.read(gameReviewProvider(_gameId).future);

    await review.toggleTag(ply: 27, san: 'Nxe5', tagId: 'hanging_piece', info: _info);

    expect((await container.read(gameReviewProvider(_gameId).future)).tagsAt(27), {
      'hanging_piece',
    });
    // 5 XP for the tag, 15 for the "Honest Mirror" achievement (first mistake tagged).
    final progression = container.read(progressionProvider).value!;
    expect(progression.totalXp, kMoveTaggedXp + 15);
    expect(
      progression.achievements.firstWhere((a) => a.achievement.id == 'honest_mirror').earnedAt,
      isNotNull,
    );
    final games = await container.read(reviewedGamesProvider.future);
    expect(games.single.info.opponent, 'Bob');
    expect(games.single.tags.single.san, 'Nxe5');

    await review.toggleTag(ply: 27, san: 'Nxe5', tagId: 'hanging_piece', info: _info);

    expect((await container.read(gameReviewProvider(_gameId).future)).tagsAt(27), isEmpty);
    // The achievement stays earned, with its XP.
    expect(container.read(progressionProvider).value!.totalXp, 15);
    expect(await container.read(reviewedGamesProvider.future), isEmpty);
  });

  test('a game tag puts the game among the reviewed ones, without XP', () async {
    final container = await _container();
    container.listen(gameReviewProvider(_gameId), (_, _) {});
    container.listen(reviewedGamesProvider, (_, _) {});
    final review = container.read(gameReviewProvider(_gameId).notifier);
    await container.read(gameReviewProvider(_gameId).future);

    await review.toggleVerdict(tagId: kStrongGameTagId, info: _info);
    await review.toggleVerdict(tagId: 'instructive', info: _info);

    expect((await container.read(gameReviewProvider(_gameId).future)).verdicts, {
      kStrongGameTagId,
      'instructive',
    });
    expect(container.read(progressionProvider).value!.totalXp, 0);
    final games = await container.read(reviewedGamesProvider.future);
    expect(games.single.verdicts, {kStrongGameTagId, 'instructive'});

    await review.toggleVerdict(tagId: kStrongGameTagId, info: _info);
    await review.toggleVerdict(tagId: 'instructive', info: _info);

    expect((await container.read(gameReviewProvider(_gameId).future)).verdicts, isEmpty);
    expect(await container.read(reviewedGamesProvider.future), isEmpty);
  });

  test('the game tags can be edited', () async {
    final container = await makeContainer();
    final list = container.read(verdictTagListProvider.notifier);
    expect(container.read(verdictTagListProvider), kStarterVerdictTags);

    await list.add('Swindle', VerdictKind.neutral);
    await list.remove('collapsed');

    final tags = container.read(verdictTagListProvider);
    expect(tags.any((tag) => tag.label == 'Swindle' && tag.kind == VerdictKind.neutral), isTrue);
    expect(tags.any((tag) => tag.id == 'collapsed'), isFalse);
    // A removed game tag is still known, for the games that have it.
    expect(list.byId('collapsed')?.label, 'Collapsed');
  });

  test('the tag list can be edited', () async {
    final container = await makeContainer();
    final tagList = container.read(tagListProvider.notifier);
    expect(container.read(tagListProvider), kStarterTags);

    await tagList.add('Rushed move', TagKind.mistake);
    await tagList.rename('good_plan', 'Great plan');
    await tagList.remove('time_trouble');

    final tags = container.read(tagListProvider);
    expect(tags.any((tag) => tag.label == 'Rushed move' && tag.kind == TagKind.mistake), isTrue);
    expect(tags.firstWhere((tag) => tag.id == 'good_plan').label, 'Great plan');
    expect(tags.any((tag) => tag.id == 'time_trouble'), isFalse);
    // A removed tag is still known, for the moves that have it.
    expect(tagList.byId('time_trouble')?.label, 'Time trouble');

    await tagList.restoreStarterTags();

    expect(container.read(tagListProvider).any((tag) => tag.id == 'time_trouble'), isTrue);
    expect(container.read(tagListProvider).any((tag) => tag.label == 'Rushed move'), isTrue);
  });

  test('the tags have editable descriptions, the starter ones from the start', () async {
    final container = await makeContainer();
    final tagList = container.read(tagListProvider.notifier);
    expect(kStarterTags.every((tag) => tag.meaning != null), isTrue);

    await tagList.edit('hanging_piece', label: 'Hung a piece', description: 'Mine, again.');
    await tagList.edit('good_plan', label: 'Good plan', description: '');
    await tagList.add('Rushed move', TagKind.mistake, description: 'Moved without looking.');

    final tags = container.read(tagListProvider);
    final hanging = tags.firstWhere((tag) => tag.id == 'hanging_piece');
    expect((hanging.label, hanging.meaning), ('Hung a piece', 'Mine, again.'));
    expect(tags.firstWhere((tag) => tag.id == 'good_plan').meaning, isNull);
    expect(tags.last.meaning, 'Moved without looking.');
    // Kept as stored, the cleared one too.
    expect(readStoredTagList(), tags);

    // A tag stored before descriptions existed gets its starter tag's.
    final old = GameTag.fromJson(const {
      'id': 'missed_tactic',
      'label': 'Missed it',
      'kind': 'mistake',
    });
    expect(old.meaning, kStarterTags.firstWhere((tag) => tag.id == 'missed_tactic').meaning);
  });
}
