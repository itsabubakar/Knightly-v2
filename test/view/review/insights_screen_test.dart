import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/review/insights_screen.dart';
import 'package:lichess_mobile/src/view/review/review_card.dart';
import 'package:lichess_mobile/src/view/review/to_tag_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../network/fake_http_client_factory.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// Lets the database work (real time) run between the frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Opens [home] signed in, with one reviewed game two days ago (Missed tactic on moves 16 and 23,
/// no lesson, lost) and one mistake the analysis flagged in it on move 11, not tagged.
Future<void> _open(WidgetTester tester, Widget home) async {
  final app = await makeTestProviderScopeApp(
    tester,
    authUser: fakeAuthUser,
    home: home,
    overrides: {
      httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
        (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
      ),
    },
  );
  await tester.pumpWidget(app);
  await tester.pump();

  final container = ProviderScope.containerOf(tester.element(find.byWidget(home)));
  final db = (await tester.runAsync(() => container.read(knightlyDatabaseProvider.future)))!;
  final playedAt = DateTime.now().subtract(const Duration(days: 2));
  await tester.runAsync(() async {
    await db.insert('game_review', {
      'gameId': 'game0001',
      'userId': 'testuser',
      'opponent': 'MarcoP',
      'playedAt': playedAt.millisecondsSinceEpoch,
      'orientation': 'white',
      'note': '',
      'plies': 60,
      'updatedAt': playedAt.millisecondsSinceEpoch,
    });
    for (final ply in [31, 45]) {
      await db.insert('move_tag', {
        'gameId': 'game0001',
        'userId': 'testuser',
        'ply': ply,
        'san': 'Nxe5',
        'tag': 'missed_tactic',
        'createdAt': playedAt.millisecondsSinceEpoch,
      });
    }
    await db.insert('game_record', {
      'id': 'game0001',
      'userId': 'testuser',
      'speed': 'rapid',
      'result': 'loss',
      'finishedAt': playedAt.millisecondsSinceEpoch,
    });
    await saveTrainingCard(
      db,
      userId: fakeAuthUser.user.id,
      id: 'mistake:game0001:20',
      kind: TrainingKind.mistake,
      sourceId: 'game0001',
      fen: kInitialFEN,
      answer: 'e2e4',
      path: const [],
      orientation: Side.white,
      title: 'vs MarcoP, move 11',
      played: 'a2a3',
    );
  });
  container.invalidate(reviewedGamesProvider);
  container.invalidate(movesToTagProvider);
  await _settle(tester);
}

void main() {
  testWidgets('your patterns, and the flagged moves you tag', (tester) async {
    await _open(tester, const InsightsScreen());

    // None the period before: it grew.
    expect(find.text('Missed tactic keeps coming back.'), findsOne);
    expect(find.text('1 move to tag'), findsOne);

    // The flagged move: tagged, it leaves the queue.
    await tester.tap(find.byKey(const ValueKey('moves-to-tag')));
    await tester.pumpAndSettle();
    expect(find.byType(ToTagScreen), findsOne);
    expect(find.text('You played a3'), findsOne);
    await tester.ensureVisible(find.byKey(const ValueKey('to-tag-hanging_piece')));
    await tester.tap(find.byKey(const ValueKey('to-tag-hanging_piece')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('to-tag-save')));
    await tester.tap(find.byKey(const ValueKey('to-tag-save')));
    await _settle(tester);
    expect(find.textContaining('Nothing to tag'), findsOne);

    // Back on the insights: the new pattern is there, and nothing is left to tag.
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('1 move to tag'), findsNothing);
    await tester.tap(find.text('Patterns'));
    await tester.pumpAndSettle();
    expect(find.text('Missed tactic'), findsOne);
    expect(find.text('Hanging piece'), findsOne);
  });

  testWidgets('the Progress card leads to the reviewed games, in the Games tab', (tester) async {
    const card = Scaffold(body: SingleChildScrollView(child: ReviewCard()));
    await _open(tester, card);

    expect(find.text('Missed tactic keeps coming back.'), findsOne);
    expect(find.text('1 move to tag'), findsOne);
    expect(find.text('1 game reviewed'), findsOne);

    await tester.tap(find.byKey(const ValueKey('insights-card-reviewed')));
    await _settle(tester);
    await tester.pumpAndSettle();

    // The Games tab, with all the games.
    expect(find.byType(InsightsScreen), findsOne);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const ValueKey('games-filter-All'))).selected,
      isTrue,
    );
    expect(find.byKey(const ValueKey('reviewed-game-game0001')), findsOne);
    expect(find.text('1 to tag'), findsOne);
    expect(find.text('No game tags yet'), findsOne);
  });
}
