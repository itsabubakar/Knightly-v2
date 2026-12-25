import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/review/auto_tag_run_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../mock_server_responses.dart';
import '../../model/auth/fake_auth_storage.dart';
import '../../network/fake_http_client_factory.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// Lets the database work (real time) run between the frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('Auto-tag games: pick the range, the run, what it found', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: Scaffold(
        body: Column(
          children: [
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showAutoTagRangeSheet(context),
                child: const Text('open'),
              ),
            ),
            const AutoTagFloatingBar(),
          ],
        ),
      ),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(
            () => MockClient(
              (request) => request.url.path == '/api/games/user/testuser'
                  ? mockResponse(mockUserRecentGameResponse('testUser'), 200)
                  : mockResponse('', 404),
            ),
          ),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await _settle(tester);

    // The finished standard games of the range, none tagged yet.
    expect(find.text('Auto-tag your games'), findsOne);
    expect(find.text('Tag 2 games'), findsOne);

    // Pick dates: the dates and the time controls.
    expect(find.byKey(const ValueKey('auto-tag-from')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('auto-tag-pick-dates')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('auto-tag-from')), findsOne);
    expect(find.text('Correspondence'), findsOne);
    await tester.tap(find.byKey(const ValueKey('auto-tag-days-30')));
    await _settle(tester);

    // The run, then what it found: the games can't be loaded here, so nothing.
    await tester.tap(find.byKey(const ValueKey('auto-tag-start')));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Tagging your games'), findsOne);
    expect(find.text('2 games tagged.'), findsOne);
    expect(find.text('2 games had nothing flagged'), findsOne);

    // The run belongs to the app: back on the screen below, the floating bar says it's done, for a
    // few seconds.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('auto-tag-floating-bar')), findsOne);
    expect(find.text('2 games tagged'), findsOne);
    expect(find.text('0 tags added · your 0 kept'), findsOne);
    await tester.pump(const Duration(seconds: 9));
    expect(find.byKey(const ValueKey('auto-tag-floating-bar')), findsNothing);
  });
}
