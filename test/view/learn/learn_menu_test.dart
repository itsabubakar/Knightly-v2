import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/study/study_controller.dart';
import 'package:lichess_mobile/src/view/learn/learn_menu.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_provider_scope.dart';

void main() {
  testWidgets('Study continues the study last opened, All studies opens the list', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: SingleChildScrollView(child: LearnMenu())),
      defaultPreferences: {kLastStudyKey: 'abcd1234|Caro-Kann repertoire'},
    );
    await tester.pumpWidget(app);

    expect(find.text('Continue: Caro-Kann repertoire'), findsOneWidget);
    expect(find.byKey(const ValueKey('learn-all-studies')), findsOneWidget);
  });

  testWidgets('no study opened yet: Study opens the list, no All studies row', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(body: SingleChildScrollView(child: LearnMenu())),
    );
    await tester.pumpWidget(app);

    expect(find.textContaining('Continue:'), findsNothing);
    expect(find.byKey(const ValueKey('learn-all-studies')), findsNothing);
  });
}
