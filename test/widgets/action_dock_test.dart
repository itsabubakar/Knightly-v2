import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/widgets/action_dock.dart';
import 'package:material_ui/material_ui.dart';

import '../test_provider_scope.dart';

void main() {
  testWidgets('short answers on the line of the question, the primary on the right', (
    tester,
  ) async {
    var accepted = 0;
    final app = await makeTestProviderScopeApp(
      tester,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ActionDock(
            title: 'Your opponent offers a draw',
            subtitle: 'Accepting ends the game ½–½.',
            buttons: [
              (label: 'Accept', onPressed: () => accepted++, key: null),
              (label: 'Decline', onPressed: () {}, key: null),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(app);

    expect(find.text('Your opponent offers a draw'), findsOneWidget);
    expect(find.text('Accepting ends the game ½–½.'), findsOneWidget);
    // On the line of the question.
    expect(
      tester.getCenter(find.byType(FilledButton)).dy,
      moreOrLessEquals(tester.getCenter(find.byType(OutlinedButton)).dy),
    );
    expect(
      tester.getTopLeft(find.byType(FilledButton)).dx,
      greaterThan(tester.getTopLeft(find.byType(OutlinedButton)).dx),
    );
    await tester.tap(find.text('Accept'));
    expect(accepted, 1);
  });

  testWidgets('longer answers on a row of their own, sharing its width', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(
        body: ActionDock(
          title: 'Your opponent left the game',
          buttons: [
            (label: 'Claim victory', onPressed: null, key: null),
            (label: 'Call it a draw', onPressed: null, key: null),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app);

    expect(
      tester.getSize(find.byType(FilledButton)).width,
      tester.getSize(find.byType(OutlinedButton)).width,
    );
    expect(
      tester.getTopLeft(find.byType(FilledButton)).dy,
      greaterThan(tester.getBottomLeft(find.text('Your opponent left the game')).dy),
    );
  });

  testWidgets('disabled buttons stay in place (a countdown)', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      home: const Scaffold(
        body: ActionDock(
          title: 'Your opponent left the game',
          trailing: '12 s',
          buttons: [
            (label: 'Claim victory', onPressed: null, key: null),
            (label: 'Call it a draw', onPressed: null, key: null),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app);

    expect(find.text('12 s'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
  });
}
