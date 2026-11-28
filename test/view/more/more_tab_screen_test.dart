import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/more/more_tab_screen.dart';

import '../../mock_server_responses.dart';
import '../../model/auth/fake_auth_storage.dart';
import '../../network/fake_http_client_factory.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

/// The account, with its play time and game count.
final _account = mockApiAccountResponse(fakeAuthUser.user.name).replaceFirst(
  '"perfs": {',
  '"playTime": {"total": 1123200, "tv": 0}, '
      '"count": {"all": 642, "win": 300, "draw": 42, "loss": 300, "bookmark": 0}, "perfs": {',
);

void main() {
  Future<void> pumpProfile(WidgetTester tester, ShowRatings showRatings) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const MoreTabScreen(),
      authUser: fakeAuthUser,
      overrides: {
        showRatingsPrefProvider: showRatingsPrefProvider.overrideWith((ref) => showRatings),
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(
            () => MockClient((request) {
              if (request.url.path == '/api/account') return mockResponse(_account, 200);
              return mockResponse('', 404);
            }),
          ),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }

  testWidgets('the header: name, ratings by time control, hours played', (tester) async {
    await pumpProfile(tester, ShowRatings.yes);

    expect(find.text(fakeAuthUser.user.name), findsOneWidget);
    expect(find.textContaining('member since'), findsOneWidget);
    expect(find.text('1681'), findsOneWidget);
    expect(find.text('1677'), findsOneWidget);
    // lichess's play time in hours (1,123,200 s).
    expect(find.text('312 h played · 642 games'), findsOneWidget);
  });

  testWidgets('ratings hidden: games, hours and puzzles instead of ratings', (tester) async {
    await pumpProfile(tester, ShowRatings.no);

    expect(find.text('1681'), findsNothing);
    expect(find.text('642'), findsOneWidget);
    expect(find.text('games played'), findsOneWidget);
    expect(find.text('312'), findsOneWidget);
    expect(find.text('h played'), findsOneWidget);
  });

  testWidgets('the tools, as a grid', (tester) async {
    await pumpProfile(tester, ShowRatings.yes);
    await tester.scrollUntilVisible(find.text('Import PGN'), 200.0);
    for (final tool in ['Analysis board', 'Opening explorer', 'Board editor', 'Import PGN']) {
      expect(find.text(tool), findsOneWidget);
    }
  });
}
