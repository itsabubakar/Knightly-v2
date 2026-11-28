import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/daily_training/daily_goals.dart';
import 'package:lichess_mobile/src/view/settings/training_goals_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_provider_scope.dart';

void main() {
  testWidgets('a preset sets the targets; a task turned off makes the goals custom', (
    tester,
  ) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: const TrainingGoalsScreen(),
    );
    await tester.pumpWidget(app);
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(TrainingGoalsScreen)));

    expect(find.text('Custom'), findsNothing);
    expect(find.text('1 game'), findsOneWidget);
    expect(find.text('20 min'), findsOneWidget);

    await tester.tap(find.text('Serious'));
    await tester.pump();
    expect(container.read(dailyGoalsProvider).preset, DailyGoalsPreset.serious);
    expect(find.text('3 games'), findsOneWidget);
    expect(find.text('45 min'), findsOneWidget);

    // More study: custom goals.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('goal-study')),
        matching: find.bySemanticsLabel('More'),
      ),
    );
    await tester.pump();
    expect(container.read(dailyGoalsProvider).studyMinutes, 60);
    expect(find.text('Custom'), findsOneWidget);

    // The review turned off: 3 tasks on, its stepper gone.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('goal-review')), matching: find.byType(Switch)),
    );
    await tester.pump();
    expect(container.read(dailyGoalsProvider).review, isFalse);
    expect(find.text('3 of 4 on'), findsOneWidget);

    // The streak on all tasks.
    await tester.tap(find.text('All'));
    await tester.pump();
    expect(container.read(dailyGoalsProvider).tasksForStreak, 3);
  });
}
