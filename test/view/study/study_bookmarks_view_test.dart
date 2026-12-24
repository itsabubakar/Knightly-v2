import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/binding/binding.dart';
import 'package:lichess_mobile/src/model/study/study_bookmarks.dart';
import 'package:lichess_mobile/src/view/study/study_bookmarks_view.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

final _bookmarks = jsonEncode([
  {
    'id': 'abcd1234',
    'name': 'Endgame essentials',
    'ownerName': 'Coach',
    'nbChapters': 12,
    'bookmarkedAt': '2026-11-16T10:00:00.000',
  },
  {
    'id': 'efgh5678',
    'name': 'Caro-Kann repertoire',
    'ownerName': null,
    'nbChapters': 5,
    'bookmarkedAt': '2026-11-15T10:00:00.000',
  },
]);

void main() {
  testWidgets('lists the bookmarked studies and removes a bookmark', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const BookmarkedStudiesScreen(),
      defaultPreferences: {kStudyBookmarksStorageKey: _bookmarks},
    );
    await tester.pumpWidget(app);

    expect(find.text('Endgame essentials'), findsOneWidget);
    expect(find.text('Caro-Kann repertoire'), findsOneWidget);
    expect(find.text('Coach · 12 Chapters'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove bookmark').first);
    await tester.pump();

    expect(find.text('Endgame essentials'), findsNothing);
    expect(find.text('Caro-Kann repertoire'), findsOneWidget);
    // The removal is saved.
    final stored = LichessBinding.instance.sharedPreferences.getString(kStudyBookmarksStorageKey);
    expect(stored, isNot(contains('Endgame essentials')));
  });

  testWidgets('the Home section says how to bookmark without bookmarks', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: BookmarkedStudiesSection()),
    );
    await tester.pumpWidget(app);

    expect(findSectionHeader('Bookmarked studies'), findsOneWidget);
    expect(find.textContaining('No bookmarked studies yet.'), findsOneWidget);
    expect(find.text('Browse studies →'), findsOneWidget);
  });

  testWidgets('the Home section shows the most recently opened first', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: BookmarkedStudiesSection()),
      defaultPreferences: {
        kStudyBookmarksStorageKey: _bookmarks,
        // The second bookmark, opened on its 2nd chapter.
        'knightly.studyLastOpened.efgh5678': '${DateTime.now().toIso8601String()}|1',
      },
    );
    await tester.pumpWidget(app);

    final titles = tester
        .widgetList<Text>(find.descendant(of: find.byType(ListTile), matching: find.byType(Text)))
        .map((text) => text.data)
        .toList();
    expect(titles.first, 'Caro-Kann repertoire');
    expect(find.textContaining('Chapter 2 of'), findsOneWidget);
  });

  testWidgets('the Home section shows at most the latest bookmarks', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: BookmarkedStudiesSection(maxItems: 1)),
      defaultPreferences: {kStudyBookmarksStorageKey: _bookmarks},
    );
    await tester.pumpWidget(app);

    expect(findSectionHeader('Bookmarked studies'), findsOneWidget);
    expect(find.text('Endgame essentials'), findsOneWidget);
    expect(find.text('Caro-Kann repertoire'), findsNothing);
  });
}
