import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/shared_pgn_service.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/widgets/pgn.dart';
import 'package:material_ui/material_ui.dart';

import '../../model/auth/fake_auth_storage.dart';
import '../../test_provider_scope.dart';

/// A Chess Tempo problem: Black's 1...Rd2 sets it up, White finds 1.Bc3, Rxe2 2.Bxa5.
const _problem = '''
[Event "CT Problem"]
[Site "Chesstempo.com"]
[SetUp "1"]
[FEN "2R5/6pk/4pn2/q6p/8/3rPPP1/1B2Q2P/5K2 b - - 0 0"]

1...Rd2 1.Bc3 Rxe2 2.Bxa5 *
''';

void _mockWakelock(WidgetTester tester) =>
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );

void main() {
  testWidgets('New puzzle › Analyse: the solution hidden until Show, then saved from the board', (
    tester,
  ) async {
    _mockWakelock(tester);
    final shared = sharedPosition(_problem)!;
    final app = await makeTestProviderScopeApp(
      tester,
      authUser: fakeAuthUser,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            NewPuzzleScreen.buildRoute(
              fen: shared.position.fen,
              source: shared.source,
              setup: shared.setup,
              answer: shared.answer,
              line: shared.line,
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // Lets the engine's search (started on opening) run out.
    await tester.pump(const Duration(seconds: 10));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('new-puzzle-analyse')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('new-puzzle-analyse')));
    await tester.pumpAndSettle();
    expect(find.byType(AnalysisScreen), findsOneWidget);
    expect(find.text('New puzzle · Chess Tempo'), findsOneWidget);
    // Only the opponent's move that sets it up: the solution is hidden.
    expect(find.textContaining('Rd2'), findsOneWidget);
    expect(find.textContaining('Bc3'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('analysis-show-solution')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('analysis-show-solution')), findsNothing);
    for (final san in ['Bc3', 'Rxe2', 'Bxa5']) {
      expect(
        find.descendant(of: find.byType(InlineMove), matching: find.textContaining(san)),
        findsOneWidget,
        reason: san,
      );
    }

    await tester.tap(find.byKey(const ValueKey('analysis-save-puzzle')));
    await tester.pumpAndSettle();
    expect(find.text("Chess Tempo's"), findsOneWidget);
    expect(find.textContaining('.Bc3 Rxe2 '), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('puzzle-save-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('puzzle-saved-title')), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
    final cards = (await tester.runAsync(() async {
      final db = await container.read(knightlyDatabaseProvider.future);
      return await readTrainingCards(db, fakeAuthUser.user.id, kind: TrainingKind.imported);
    }))!;
    expect(cards, hasLength(1));
    expect(cards.single.answer, 'b2c3');
    expect(cards.single.sourceId, 'chessTempo');

    // Done goes back to before the New puzzle screen: it went with the save.
    await tester.tap(find.byKey(const ValueKey('puzzle-saved-done')));
    await tester.pumpAndSettle();
    expect(find.byType(NewPuzzleScreen), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });
}
