import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/view/training/training_screen.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_provider_scope.dart';

Future<void> _settleDb(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// An opening card, a mistake in the opening and one in the endgame.
Future<void> _addCards(ProviderContainer container) async {
  final db = await container.read(knightlyDatabaseProvider.future);
  Future<void> add(String id, TrainingKind kind, String fen, String title) => saveTrainingCard(
    db,
    userId: fakeAuthUser.user.id,
    id: id,
    kind: kind,
    sourceId: 'abcdefgh',
    fen: fen,
    answer: 'e2e4',
    path: const [],
    orientation: Side.white,
    title: title,
  );
  await add('opening:1:start', TrainingKind.opening, Chess.initial.fen, 'My White');
  await add('mistake:abcdefgh:8', TrainingKind.mistake, Chess.initial.fen, 'vs opponent, move 5');
  await add(
    'mistake:abcdefgh:90',
    TrainingKind.mistake,
    '8/5k2/8/8/8/8/4PK2/8 w - - 0 45',
    'vs opponent, move 45',
  );
}

void main() {
  testWidgets('From your games: the mistakes, filtered by phase', (tester) async {
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: const FromYourGamesScreen(),
    );
    await tester.pumpWidget(app);
    final container = ProviderScope.containerOf(tester.element(find.byType(FromYourGamesScreen)));
    await tester.runAsync(() => _addCards(container));
    container.invalidate(yourPuzzlesProvider);
    await _settleDb(tester);

    expect(find.text('vs opponent, move 5'), findsOneWidget);
    expect(find.text('vs opponent, move 45'), findsOneWidget);
    expect(find.text('My White'), findsNothing);

    await tester.tap(find.text('Endgame'));
    await tester.pump();
    expect(find.text('vs opponent, move 5'), findsNothing);
    expect(find.text('vs opponent, move 45'), findsOneWidget);

    await tester.tap(find.text('Opening'));
    await tester.pump();
    expect(find.text('vs opponent, move 5'), findsOneWidget);
    expect(find.text('vs opponent, move 45'), findsNothing);
  });
}
