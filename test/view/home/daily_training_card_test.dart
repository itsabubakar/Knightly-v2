import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_training.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/home/daily_training_card.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_helpers.dart';
import '../../test_provider_scope.dart';

Future<void> _settleDb(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets("today's training: the four tasks, a game played checked off, Play opens Play", (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      defaultPreferences: {kDailyGoalsChosenKey: true},
      home: const Scaffold(body: SingleChildScrollView(child: DailyTrainingCard())),
    );
    await tester.pumpWidget(app);
    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
    await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      await db.insert('game_record', {
        'id': 'today000',
        'userId': fakeAuthUser.user.id.value,
        'speed': 'rapid',
        'result': 'win',
        'finishedAt': DateTime.now().millisecondsSinceEpoch,
      });
    });
    container.invalidate(dailyTrainingProvider);
    await _settleDb(tester);

    expect(findSectionHeader("Today's training"), findsOneWidget);
    expect(find.text('1/4 done'), findsOneWidget);
    expect(findSectionHeader('Puzzle of the day'), findsOneWidget);
    expect(find.text('Play a game'), findsOneWidget);
    expect(find.text('Review a game'), findsOneWidget);
    expect(find.text('Study for 20 minutes'), findsOneWidget);
    expect(find.text('1 today'), findsOneWidget);
    expect(find.text('0/20 min in studies'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('daily-play')));
    await tester.pump();
    expect(container.read(currentBottomTabProvider), BottomTab.play);
  });

  testWidgets('the first time, the card asks; a choice sets the goals and shows the tasks', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: const Scaffold(body: SingleChildScrollView(child: DailyTrainingCard())),
    );
    await tester.pumpWidget(app);
    await _settleDb(tester);

    expect(find.text('How much will you train each day?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('goals-light')));
    await _settleDb(tester);

    expect(find.text('How much will you train each day?'), findsNothing);
    // Light: no review, 10 minutes of study.
    expect(find.text('Review a game'), findsNothing);
    expect(find.text('Study for 10 minutes'), findsOneWidget);
  });

  testWidgets('Edit opens the daily goals sheet', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      defaultPreferences: {kDailyGoalsChosenKey: true},
      home: const Scaffold(body: SingleChildScrollView(child: DailyTrainingCard())),
    );
    await tester.pumpWidget(app);
    await _settleDb(tester);

    await tester.tap(find.byKey(const ValueKey('daily-goals-edit')));
    await tester.pumpAndSettle();
    expect(find.text('Daily goals'), findsOneWidget);
    expect(find.text('A day counts when'), findsOneWidget);
  });
}
