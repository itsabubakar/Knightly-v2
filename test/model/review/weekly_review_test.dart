import 'package:dartchess/dartchess.dart' show Side;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/notifications/reminders.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/network/http.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_container.dart';
import '../../test_helpers.dart';
import '../auth/fake_auth_storage.dart';

ReviewedGame _game(String id, DateTime playedAt, Map<int, String> tags) => (
  info: (
    gameId: GameId(id),
    opponent: 'Bob',
    playedAt: playedAt,
    orientation: Side.white,
    plies: null,
  ),
  tags: [for (final MapEntry(:key, :value) in tags.entries) (ply: key, san: 'e4', tagId: value)]
      .toIList(),
  note: '',
  verdicts: const ISetConst({}),
);

WeekGame _weekGame(String id, GameResult? result, int flagged) => (
  id: GameId(id),
  opponent: 'Bob',
  side: Side.white,
  result: result,
  playedAt: DateTime(2026, 11, 25),
  flagged: flagged,
  reviewed: false,
);

void main() {
  test('the review is ready on the chosen day and time, for the 7 days before', () {
    // Wednesday 2 December 2026, 09:00: the last Saturday 11:00 is 28 November.
    final readyAt = lastWeeklyReviewTime(DateTime.saturday, (
      hour: 11,
      minute: 0,
    ), DateTime(2026, 12, 2, 9));
    expect(readyAt, DateTime(2026, 11, 28, 11));
    // On the Saturday, before 11:00: the week before.
    expect(
      lastWeeklyReviewTime(DateTime.saturday, (hour: 11, minute: 0), DateTime(2026, 11, 28, 10)),
      DateTime(2026, 11, 21, 11),
    );
    expect(weekWindow(readyAt), (from: DateTime(2026, 11, 21, 11), to: readyAt));
    expect(weekKeyOf(readyAt), '2026-11-28');
  });

  test('a notification for each of the next two reviews, when on', () {
    final now = DateTime(2026, 12, 2, 9);
    final reminders = planWeeklyReminders(const ReminderPrefs(), now);
    expect(reminders.map((r) => r.at), [DateTime(2026, 12, 5, 11), DateTime(2026, 12, 12, 11)]);
    expect(reminders.first.title, 'Your weekly review is ready');
    expect(planWeeklyReminders(const ReminderPrefs(weeklyReview: false), now), isEmpty);
  });

  test('the games to review: losses first, then the most flagged', () {
    final games = [
      _weekGame('win00001', GameResult.win, 5),
      _weekGame('draw0001', GameResult.draw, 0),
      _weekGame('loss0001', GameResult.loss, 1),
      _weekGame('loss0002', GameResult.loss, 3),
    ]..sort(compareWeekGames);
    expect(games.map((g) => g.id.value), ['loss0002', 'loss0001', 'draw0001', 'win00001']);
  });

  test('the focus options: this week against the 4 weeks before', () {
    final window = (from: DateTime(2026, 11, 21, 11), to: DateTime(2026, 11, 28, 11));
    final options = focusOptionsOf(
      [
        _game('thisweek', DateTime(2026, 11, 25), {31: 'missed_tactic', 45: 'missed_tactic'}),
        _game('earlier1', DateTime(2026, 11, 10), {
          12: 'hanging_piece',
          14: 'hanging_piece',
          16: 'hanging_piece',
          18: 'hanging_piece',
        }),
        _game('earlier2', DateTime(2026, 11, 3), {33: 'missed_tactic', 60: 'good_plan'}),
      ],
      window,
      kindOf: (id) => kStarterTags.where((tag) => tag.id == id).firstOrNull?.kind,
    );
    expect(options.map((o) => o.tagId), ['missed_tactic', 'hanging_piece']);
    expect(options.first.thisWeek, 2);
    expect(options.first.usual, 0.25);
    expect(options.first.phase, GamePhase.middlegame);
    expect(options.last.usual, 1.0);
  });

  test('finishing saves the focus and rule, once, with its XP', () async {
    final container = await makeContainer(
      authUser: fakeAuthUser,
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
        ),
      },
    );
    await container.read(progressionProvider.future);
    container.listen(currentFocusProvider, (_, _) {});
    final actions = container.read(weeklyReviewActionsProvider);

    await actions.finish(
      weekKey: '2026-11-28',
      focusTag: 'hanging_piece',
      rule: '  Check every capture ',
      ruleKept: RuleKept.mostly,
    );
    await actions.finish(
      weekKey: '2026-11-28',
      focusTag: 'hanging_piece',
      rule: 'Check every capture',
      ruleKept: RuleKept.mostly,
    );

    expect(await container.read(currentFocusProvider.future), (
      focusTag: 'hanging_piece',
      rule: 'Check every capture',
    ));
    expect(container.read(progressionProvider).value!.totalXp, kWeeklyReviewXp);
    final db = await container.read(knightlyDatabaseProvider.future);
    expect(await db.query('weekly_review'), hasLength(1));
  });

  test(
    "the month's weeks: each focus at the start and end of its week, and the rule kept",
    () async {
      final container = await makeContainer(
        authUser: fakeAuthUser,
        overrides: {
          httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
            (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
          ),
        },
      );
      await container.read(progressionProvider.future);
      final db = await container.read(knightlyDatabaseProvider.future);
      // Hanging piece: 2 moves the week before the 14 November review, 1 the week after.
      for (final (id, day, plies) in [
        ('before01', 10, [12, 20]),
        ('after001', 17, [30]),
      ]) {
        await db.insert('game_review', {
          'gameId': id,
          'userId': 'testuser',
          'opponent': 'Bob',
          'playedAt': DateTime(2026, 11, day).millisecondsSinceEpoch,
          'orientation': 'white',
          'note': '',
          'updatedAt': 0,
        });
        for (final ply in plies) {
          await db.insert('move_tag', {
            'gameId': id,
            'userId': 'testuser',
            'ply': ply,
            'san': 'e4',
            'tag': 'hanging_piece',
            'createdAt': 0,
          });
        }
      }
      await db.insert('move_comment', {
        'gameId': 'after001',
        'moves': List.filled(30, 'e2e4').join(' '),
        'text': 'Left the knight',
        'updatedAt': 0,
      });
      final actions = container.read(weeklyReviewActionsProvider);
      await actions.finish(
        weekKey: '2026-11-14',
        focusTag: 'hanging_piece',
        rule: 'Check every capture',
        ruleKept: null,
      );
      await actions.finish(
        weekKey: '2026-11-21',
        focusTag: 'hanging_piece',
        rule: 'Check every capture',
        ruleKept: RuleKept.mostly,
      );
      container.listen(monthWeeksProvider((year: 2026, month: 11)), (_, _) {});

      final result = await container.read(monthWeeksProvider((year: 2026, month: 11)).future);
      expect(result.weeks, hasLength(2));
      expect(result.weeks.first.start, 2);
      expect(result.weeks.first.end, 1);
      // Said in the next review.
      expect(result.weeks.first.ruleKept, RuleKept.mostly);
      expect(result.weeks.last.ruleKept, isNull);
      expect((result.tagged, result.noted), (3, 1));
    },
  );
}
