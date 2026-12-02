import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/blog/blog.dart';
import 'package:lichess_mobile/src/model/blog/blog_article.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/blog/blog_reader_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_provider_scope.dart';

const _feed = '''
<?xml version="1.0" encoding="utf-8"?>
<feed xml:lang="en" xmlns="http://www.w3.org/2005/Atom">
<entry xml:lang="en"><id>https://lichess.org/@/Lichess/blog/wcc-round-3/AilRgfs7</id>
<content type="html">&lt;p&gt;A hard-fought game.&lt;/p&gt;</content></entry>
</feed>''';

final _post = BlogPost(
  id: const StringId('AilRgfs7'),
  title: 'WCC Round 3',
  slug: 'wcc-round-3',
  createdAt: DateTime(2026, 11, 27),
  url: Uri.parse('/@/lichess/blog/wcc-round-3/AilRgfs7'),
);

const _feedWithGame = '''
<?xml version="1.0" encoding="utf-8"?>
<feed xml:lang="en" xmlns="http://www.w3.org/2005/Atom">
<entry xml:lang="en"><id>https://lichess.org/@/Lichess/blog/wcc-round-3/AilRgfs7</id>
<content type="html">&lt;p&gt;The decisive game.&lt;/p&gt;&lt;iframe src="https://lichess.org/embed/game/AbCd1234#3"&gt;&lt;/iframe&gt;</content></entry>
</feed>''';

const _gamePgn = '''
[Event "Titled Arena"]
[TimeControl "600+5"]
[White "AnaB"]
[Black "BlitzBaron"]
[Result "1-0"]
[Opening "Ruy Lopez: Berlin Defense"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 Nf6 1-0
''';

void main() {
  testWidgets('an embedded lichess game is a board to step through', (tester) async {
    final mockClient = MockClient((request) async {
      return switch (request.url.path) {
        '/@/lichess/blog.atom' => http.Response(_feedWithGame, 200),
        '/game/export/AbCd1234' => http.Response(_gamePgn, 200),
        _ => http.Response('', 404),
      };
    });
    final app = await makeTestProviderScopeApp(
      tester,
      home: BlogReaderScreen(_post),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => mockClient),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    expect(find.text('The decisive game.'), findsOneWidget);
    expect(find.text('AnaB – BlitzBaron'), findsOneWidget);
    expect(find.text('1–0 · Rapid · Titled Arena'), findsOneWidget);
    // At the move the post points to (#3).
    expect(find.text('2.Nf3 · move 3 of 6'), findsOneWidget);

    await tester.tap(find.byTooltip('Next move'));
    await tester.pump();
    expect(find.text('2…Nc6 · move 4 of 6'), findsOneWidget);

    await tester.tap(find.byTooltip('First move'));
    await tester.pump();
    expect(find.text('Start · move 0 of 6'), findsOneWidget);
  });

  testWidgets('reads a post in the app and saves it, with Undo', (tester) async {
    final mockClient = MockClient((request) async {
      if (request.url.path == '/@/lichess/blog.atom') return http.Response(_feed, 200);
      return http.Response('', 404);
    });
    final app = await makeTestProviderScopeApp(
      tester,
      home: BlogReaderScreen(_post),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => mockClient),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    expect(find.text('WCC Round 3'), findsOneWidget);
    expect(find.text('A hard-fought game.'), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(BlogReaderScreen)));
    await tester.tap(find.byKey(const ValueKey('blog-save')));
    await tester.pumpAndSettle();
    expect(container.read(savedArticlesProvider).single.markdown, 'A hard-fought game.');
    expect(find.byIcon(Icons.bookmark), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(container.read(savedArticlesProvider), isEmpty);
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
  });
}
