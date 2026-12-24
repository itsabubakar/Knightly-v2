import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/model/review/weekly_plan.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/review/weekly_review_screen.dart';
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

void main() {
  testWidgets('the steps of an empty week, then a rule and a plan for next week', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: const WeeklyReviewScreen(),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => MockClient((_) => mockResponse('', 404))),
        ),
      },
    );
    await tester.pumpWidget(app);
    await _settle(tester);
    // The progression loaded, as in the app: finishing recounts it.
    final scope = ProviderScope.containerOf(tester.element(find.text('Your week.')));
    final sub = scope.listen(progressionProvider, (_, _) {});
    await _settle(tester);
    expect(sub.read().value, isNotNull);

    expect(find.text('Your week.'), findsOne);
    // Nothing to tag or redo in an empty week: those steps are left out.
    for (final title in ['No games.', 'What came back.', 'One focus.', 'One rule.', 'The plan.']) {
      await tester.tap(find.byKey(const ValueKey('weekly-next')));
      await tester.pump();
      expect(find.text(title), findsOne);
      if (title == 'One rule.') {
        await tester.tap(find.byKey(const ValueKey('write-rule')));
        await tester.pump();
        await tester.enterText(find.byKey(const ValueKey('own-rule')), 'Check every capture');
      }
    }

    // The plan: no check-in this week.
    await tester.tap(find.byKey(const ValueKey('plan-check-in')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('weekly-finish')));
    await _settle(tester);

    expect(find.text('Review done.'), findsOne);
    expect(find.text('Check every capture'), findsOne);
    expect(find.text('10 puzzles a day · redo Mon, Wed, Fri'), findsOne);

    final container = ProviderScope.containerOf(tester.element(find.text('Review done.')));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      final row = (await db.query('weekly_review')).single;
      expect(decodeWeeklyPlan(row['plan'])?.checkIn, isFalse);
    });
  });
}
