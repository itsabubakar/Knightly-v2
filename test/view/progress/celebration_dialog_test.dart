import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/view/progress/celebration_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_provider_scope.dart';

void main() {
  Future<void> celebrate(WidgetTester tester, Celebration celebration) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCelebrations(context, [celebration]),
            child: const Text('celebrate'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('celebrate'));
    await tester.pumpAndSettle();
  }

  testWidgets('an ordinary level-up: the short sheet, not the title celebration', (tester) async {
    await celebrate(tester, LevelUp(8));
    expect(find.byType(LevelUpSheet), findsOneWidget);
    expect(find.text('Level 8'), findsOneWidget);
    expect(find.byType(CelebrationDialog), findsNothing);
  });

  testWidgets('every 10th level: the new title celebration only', (tester) async {
    await celebrate(tester, LevelUp(10));
    expect(find.byType(CelebrationDialog), findsOneWidget);
    expect(find.text('NEW TITLE · LEVEL 10'), findsOneWidget);
    expect(find.text('The Learner'), findsOneWidget);
    expect(find.byType(LevelUpSheet), findsNothing);
  });
}
