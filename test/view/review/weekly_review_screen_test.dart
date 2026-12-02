import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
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
  testWidgets('four steps, then a rule written for next week', (tester) async {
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

    expect(find.text('Your week.'), findsOne);
    for (final title in ['Games to review.', 'Redo your mistakes.', 'Next week.']) {
      await tester.tap(find.byKey(const ValueKey('weekly-next')));
      await tester.pump();
      expect(find.text(title), findsOne);
    }

    await tester.ensureVisible(find.byKey(const ValueKey('write-rule')));
    await tester.tap(find.byKey(const ValueKey('write-rule')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('own-rule')), 'Check every capture');
    await tester.tap(find.byKey(const ValueKey('weekly-finish')));
    await _settle(tester);

    expect(find.text('Review done.'), findsOne);
    expect(find.text('Check every capture'), findsOne);
  });
}
