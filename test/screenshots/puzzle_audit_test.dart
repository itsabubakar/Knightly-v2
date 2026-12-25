// Knightly: the app's other "find the move" screens, at a phone's size, for the audit of the puzzle
// flows (which screens do what, before merging them). Not a test of behaviour: it writes PNGs to
// build/screenshots/ (a*.png). The Knightly review itself is in puzzle_screens_test.dart (01-13).
//
//   flutter test test/screenshots/puzzle_audit_test.dart
@Tags(['screenshots'])
library;

import 'package:dartchess/dartchess.dart' hide File;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/book/epub_reader.dart';
import 'package:lichess_mobile/src/model/book/library.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_angle.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_batch_storage.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_providers.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_storage.dart';
import 'package:lichess_mobile/src/model/puzzle/puzzle_theme.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/book/book_reader_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/storm_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/streak_screen.dart';
import 'package:lichess_mobile/src/view/training/puzzle_detail_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../model/auth/fake_auth_storage.dart';
import '../test_helpers.dart';
import '../view/puzzle/example_data.dart';
import '../view/puzzle/storm_screen_test.dart' as storm;
import '../view/puzzle/streak_screen_test.dart' as streak;
import 'screenshot_helpers.dart';

class _MockPuzzleBatchStorage() extends Mock implements PuzzleBatchStorage;

class _MockPuzzleStorage() extends Mock implements PuzzleStorage;

/// The engine's look at a wrong move, without the engine: White mates with Qxf7#.
class _FakeMistakePuzzleService(super.ref) extends MistakePuzzleService {
  @override
  Future<MoveOutcome?> outcomeOf(String fen, Move move) async =>
      (eval: (cp: null, mate: 1), reply: 'h5f7');
}

/// 1. e4 e5 2. Qh5 Nc6 3. Bc4 and Black played Nf6?? (g6 was best).
Future<void> _saveMistakeCard(ProviderContainer container) async {
  const path = ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4'];
  final db = await container.read(knightlyDatabaseProvider.future);
  Position position = Chess.initial;
  for (final uci in path) {
    position = position.play(Move.parse(uci)!);
  }
  await saveTrainingCard(
    db,
    userId: fakeAuthUser.user.id,
    id: 'mistake:abcdefgh:5',
    kind: TrainingKind.mistake,
    sourceId: 'abcdefgh',
    fen: position.fen,
    answer: 'g7g6',
    path: path,
    orientation: Side.black,
    title: 'vs Tomas_R, move 3',
    played: 'g8f6',
    beforeEval: (cp: 30, mate: null),
    playedEval: (cp: null, mate: 1),
    bestEval: (cp: 40, mate: null),
  );
}

const List<ReaderBlock> _blocks = [
  (text: 'Game 1', heading: true, image: null),
  (text: '1 e4 e5 2 Nf3 Nc6 3 Bb5 a6', heading: false, image: null),
  (text: 'The Ruy Lopez: White pressures the knight that defends e5.', heading: false, image: null),
];

OpenedBook _opened() => (
  book: (
    title: 'Classic Games',
    author: 'A. Writer',
    cover: null,
    blocks: _blocks.toIList(),
    images: const IMapConst({}),
  ),
  text: annotateBookText([for (final b in _blocks) (text: b.text, heading: b.heading)]),
);

/// The screens keep the screen on: no plugin in tests.
void _mockWakelock(WidgetTester tester) =>
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );

void main() {
  setUpAll(() async {
    await loadScreenshotFonts();
    registerFallbackValue(PuzzleBatch(solved: IList(const []), unsolved: IList([puzzle])));
    registerFallbackValue(const PuzzleTheme(PuzzleThemeKey.mix));
    registerFallbackValue(puzzle);
  });

  testWidgets('a lichess puzzle', (tester) async {
    _mockWakelock(tester);
    final batchStorage = _MockPuzzleBatchStorage();
    final historyStorage = _MockPuzzleStorage();
    when(() => historyStorage.fetch(puzzleId: puzzle.puzzle.id)).thenAnswer((_) async => puzzle);
    when(() => historyStorage.save(puzzle: any(named: 'puzzle'))).thenAnswer((_) async {});
    when(
      () => batchStorage.fetch(
        userId: any(named: 'userId'),
        angle: any(named: 'angle'),
      ),
    ).thenAnswer((_) async => PuzzleBatch(solved: IList(const []), unsolved: IList([puzzle])));
    when(
      () => batchStorage.save(
        userId: any(named: 'userId'),
        angle: any(named: 'angle'),
        data: any(named: 'data'),
      ),
    ).thenAnswer((_) async {});
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        PuzzleScreen(angle: const PuzzleTheme(PuzzleThemeKey.mix), puzzleId: puzzle.puzzle.id),
        overrides: {
          puzzleBatchStorageProvider: puzzleBatchStorageProvider.overrideWith(
            (ref) => batchStorage,
          ),
          puzzleStorageProvider: puzzleStorageProvider.overrideWith((ref) => historyStorage),
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1));
    await shoot(tester, 'a01-lichess-puzzle');

    // A wrong move: marked, then taken back.
    await playMove(tester, 'b4', 'b5', orientation: Side.black);
    await tester.pump();
    await shoot(tester, 'a02-lichess-wrong', settle: false);
    await tester.pump(const Duration(seconds: 5));
    await shoot(tester, 'a03-lichess-after-wrong', settle: false);
  });

  testWidgets('puzzle streak', (tester) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const StreakScreen(),
        overrides: {
          lichessClientProvider: lichessClientProvider.overrideWith(
            (ref) => LichessClient(streak.client, ref),
          ),
        },
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await shoot(tester, 'a04-streak', settle: false);
  });

  testWidgets('puzzle storm', (tester) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const StormScreen(),
        overrides: {
          stormProvider: stormProvider.overrideWith((ref) => storm.mockStromRun),
          lichessClientProvider: lichessClientProvider.overrideWith(
            (ref) => LichessClient(MockClient((_) => mockResponse('', 404)), ref),
          ),
        },
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await shoot(tester, 'a05-storm', settle: false);
    // The run's clock: closed with the screen.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 4));
  });

  testWidgets('the weekly review redo', (tester) async {
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              TrainingSessionScreen.buildRoute(
                cardIds: const IListConst(['mistake:abcdefgh:5']),
                title: 'Weekly review',
                label: 'Weekly review · 4 of 6',
                onAnswered: (_) {},
              ),
            ),
            child: const Text('Open'),
          ),
        ),
        overrides: {
          mistakePuzzleServiceProvider: mistakePuzzleServiceProvider.overrideWith(
            _FakeMistakePuzzleService.new,
          ),
        },
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() => _saveMistakeCard(container));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, 'a06-redo');

    // A wrong move: played, evaluated, and answered by the opponent.
    await playMove(tester, 'g8', 'f6', orientation: Side.black);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await shoot(tester, 'a07-redo-wrong', settle: false);

    await tester.tap(find.byKey(const ValueKey('training-try-again')));
    await tester.pump();
    await playMove(tester, 'g7', 'g6', orientation: Side.black);
    await tester.pump();
    await shoot(tester, 'a08-redo-answered');
  });

  testWidgets('a puzzle of yours, its page', (tester) async {
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                Navigator.of(context).push(PuzzleDetailScreen.buildRoute('mistake:abcdefgh:5')),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('Open')));
    await tester.runAsync(() => _saveMistakeCard(container));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shoot(tester, 'a09-puzzle-detail');
  });

  testWidgets('a book: guess the move', (tester) async {
    _mockWakelock(tester);
    await tester.pumpWidget(
      await screenshotApp(
        tester,
        const BookReaderScreen(bookId: 'b1'),
        overrides: {openedBookProvider: openedBookProvider.overrideWith((ref, id) => _opened())},
      ),
    );
    await settleScreenshot(tester);
    final e5 = _opened().text.moves.indexWhere((m) => m.line.length == 2);
    await tester.tap(find.byKey(ValueKey('book-move-$e5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('book-guess-toggle')));
    await tester.pump();
    await shoot(tester, 'a10-book-guess');

    // Right, then wrong: the book's move shown, no second try.
    await playMove(tester, 'g1', 'f3');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('book-board-next')));
    await tester.pump();
    await playMove(tester, 'b8', 'a6');
    await tester.pump();
    await shoot(tester, 'a11-book-guess-wrong');
  });
}
