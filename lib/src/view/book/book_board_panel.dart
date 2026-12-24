import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/book/book_converter.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/engine/engine_budget.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_context.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_preferences.dart';
import 'package:lichess_mobile/src/model/engine/position_evaluator.dart';
import 'package:lichess_mobile/src/model/engine/work.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/offline_computer/offline_computer_game_screen.dart';
import 'package:lichess_mobile/src/widgets/board.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:material_ui/material_ui.dart';

/// The figurines shown for the piece letters of a book's moves.
const _figurines = {'K': '♔', 'Q': '♕', 'R': '♖', 'B': '♗', 'N': '♘'};

/// [token], a move as written in a book ("17.Nxd5!", "17. Nxd5"), with figurines for its piece
/// letters.
String withFigurines(String token) => token.replaceAllMapped(
  RegExp(r'(^|[\s.…=])([KQRBN])'),
  (m) => '${m.group(1)}${_figurines[m.group(2)]}',
);

/// The last move of [line] with its number: "17. Kf1", "17… Be6".
String moveLabel(IList<String> line) {
  final ply = line.length;
  final number = (ply + 1) ~/ 2;
  return ply.isOdd ? '$number. ${line.last}' : '$number… ${line.last}';
}

/// The position after [line] (SAN moves from the start position), and its last move.
(Position, Move?) _positionAfter(IList<String> line) {
  Position position = Chess.initial;
  Move? last;
  for (final san in line) {
    final move = position.parseSan(san);
    if (move == null) break;
    position = position.play(move);
    last = move;
  }
  return (position, last);
}

/// [sans], moves played from [start], as the moves of a PGN: "1. e4 e5 2. Nf3", "17... Be6 18. Qb5".
String _movetext(Position start, Iterable<String> sans) {
  final parts = <String>[];
  var ply = (start.fullmoves - 1) * 2 + (start.turn == Side.white ? 0 : 1);
  for (final (i, san) in sans.indexed) {
    if (ply.isEven) {
      parts.add('${ply ~/ 2 + 1}.');
    } else if (i == 0) {
      parts.add('${ply ~/ 2 + 1}...');
    }
    parts.add(san);
    ply++;
  }
  return parts.join(' ');
}

/// The next move of [text] after its move [move] when it continues the same line, as SAN; null when
/// the text goes on elsewhere.
String? nextBookMove(BookText text, int move) {
  if (move + 1 >= text.moves.length) return null;
  final line = text.moves[move].line;
  final next = text.moves[move + 1].line;
  if (next.length != line.length + 1) return null;
  for (var i = 0; i < line.length; i++) {
    if (next[i] != line[i]) return null;
  }
  return next.last;
}

/// The moves of [text] that carry on the line of its move [move], up to [max], as SAN: what the book
/// went on with.
IList<String> bookLineAfter(BookText text, int move, {int max = 4}) {
  final sans = <String>[];
  var at = move;
  while (sans.length < max) {
    final next = nextBookMove(text, at);
    if (next == null) break;
    sans.add(next);
    at++;
  }
  return sans.toIList();
}

/// The engine's best move in [position] after a short search, null if it found none. A board's
/// engine shown elsewhere is stopped by it: restart it after.
Future<Move?> findBestMove(
  WidgetRef ref,
  Position position, {
  required String id,
  Duration searchTime = const Duration(seconds: 4),
}) async => (await findBest(ref, position, id: id, searchTime: searchTime))?.move;

/// The engine's best move in [position] with its line, whose evaluation ([PvData.cp],
/// [PvData.mate]) says whether it wins: null if it finds none.
Future<({Move move, PvData line})?> findBest(
  WidgetRef ref,
  Position position, {
  required String id,
  Duration searchTime = const Duration(seconds: 4),
}) async {
  final evaluationContext = EvaluationContext(
    id: StringId(id),
    variant: Variant.standard,
    initialPosition: position,
  );
  final provider = positionEvaluatorProvider(evaluationContext);
  final keepAlive = ref.listenManual(provider, (_, _) {});
  final work = EvalWork(
    id: evaluationContext.id,
    variant: Variant.standard,
    threads: ref
        .read(engineBudgetProvider)
        .analysisThreads(ref.read(engineEvaluationPreferencesProvider).numEngineCores),
    searchTime: searchTime,
    multiPv: 1,
    threatMode: false,
    initialPosition: position,
    steps: const IListConst([]),
  );
  LocalEval? last;
  final done = Completer<void>();
  final subscription = ref.read(provider.notifier).evaluate(work).listen((result) {
    last = result.$2;
  }, onDone: () => done.isCompleted ? null : done.complete());
  // The stream may not end by itself: the search's time, and a little more for its last word.
  await done.future.timeout(searchTime + const Duration(seconds: 2), onTimeout: () {});
  await subscription.cancel();
  keepAlive.close();
  final line = last?.pvs.firstOrNull;
  final uci = line?.moves.firstOrNull;
  final move = uci != null ? Move.parse(uci) : null;
  return move != null && line != null && position.isLegal(move) ? (move: move, line: line) : null;
}

/// The board above a book's text in the readers: the position after a move of the book's text
/// ([line]), or a diagram's ([fen]), with buttons to close it, flip it, step through the text's
/// moves and analyse it.
///
/// Moves can be played on it for both sides, to try an idea: "your line", shown under the board
/// until Back to the book (or another move of the book). The engine stays hidden until Show engine,
/// for this board only: working out a book's moves yourself is the point.
///
/// Guess the move: the book's next move ([nextMove]) is to be played on the board before it's
/// shown; the guesses are counted while the board is open.
///
/// Make a puzzle: the book's position becomes a training card, to find the book's next move (or the
/// engine's best move when the book doesn't go on), reviewed with the user's other puzzles.
class const BookBoardPanel({
  /// The book, for the analysis board's id.
  required final String bookId,

  /// The moves from the start position to the move shown, null for a diagram.
  final IList<String>? line,

  /// The diagram's position, when [line] is null.
  final String? fen,

  /// What the board shows, for a diagram ("Diagram · White to play").
  final String? label,

  /// More about a diagram under the buttons: its side to play, squares to check.
  final Widget? details,
  required final Side orientation,

  /// Whether moves are shown with figurines.
  required final bool figurines,
  required final VoidCallback onClose,
  required final VoidCallback onFlip,

  /// Shows the previous and next moves of the text, null at its first and last.
  required final VoidCallback? onPrevious,
  required final VoidCallback? onNext,

  /// The book's next move in the same line, as SAN, for Guess the move; null if there is none.
  final String? nextMove,

  /// The book's title, for Make a puzzle: null when the position can't be a puzzle (a diagram whose
  /// side to play isn't known).
  final String? bookTitle,

  /// Where the position is in the book, for its puzzle's title ("p. 12"); the move shown when null.
  final String? place,

  /// The moves the book went on with after [line], shown against your own moves.
  final IList<String> bookLine = const IListConst([]),

  /// Squares marked on the board: a diagram's squares to check against the page.
  final ISet<Square> marked = const ISetConst({}),

  /// Whether the board is a screen of its own (a diagram opened), rather than above the text: a
  /// heading ([status]), a bigger board, and the actions at the bottom.
  final bool fullScreen = false,

  /// The heading of a full screen board: the side to play, and how the diagram was read.
  final ({String title, String subtitle})? status,

  /// In place of a full screen board's actions: a diagram to check first (its side to play, its
  /// squares).
  final Widget? check,

  /// Fixes the position (a diagram read from a page), for a full screen board.
  final VoidCallback? onFix,

  /// Next to the engine button of a full screen board: the time reading the book.
  final Widget? clock,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<BookBoardPanel> createState() => _BookBoardPanelState();
}

class _BookBoardPanelState() extends ConsumerState<BookBoardPanel> {
  /// The book's position, its last move, and the moves to it from the start ([line]) or none.
  late Position _bookPosition;
  Move? _bookLastMove;

  /// The moves played on the board from the book's position, and their SANs.
  final List<Move> _yourMoves = [];
  final List<String> _yourSans = [];

  late final ChessboardController _board;

  /// Whether moves played on the board are guesses of the book's next move; the guess made on this
  /// move (null before it), and the guesses right and made so far.
  bool _guessing = false;
  ({bool right, String bookMove})? _guess;
  int _guessesRight = 0;
  int _guesses = 0;

  /// Whether the book's position is a legal one: a misread diagram can't be a puzzle.
  bool _legal = true;

  /// Whether a puzzle of the book's position is being made.
  bool _makingPuzzle = false;

  /// Whether the engine is shown, and its last word on the position on the board.
  bool _engineShown = false;
  LocalEval? _eval;
  StreamSubscription<EvalResult>? _evalSubscription;
  ProviderSubscription<Object?>? _evaluatorKeepAlive;

  Position get _position {
    var position = _bookPosition;
    for (final move in _yourMoves) {
      position = position.play(move);
    }
    return position;
  }

  @override
  void initState() {
    super.initState();
    _setBookPosition();
    _board = ChessboardController(game: _gameData());
  }

  @override
  void didUpdateWidget(BookBoardPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line || oldWidget.fen != widget.fen) {
      // Another move of the book: your line is dropped.
      _setBookPosition();
      _yourMoves.clear();
      _yourSans.clear();
      _guess = null;
      _positionChanged(animate: false);
    }
  }

  @override
  void dispose() {
    _stopEngine();
    _board.dispose();
    super.dispose();
  }

  void _setBookPosition() {
    _legal = true;
    if (widget.line case final line?) {
      final (position, lastMove) = _positionAfter(line);
      _bookPosition = position;
      _bookLastMove = lastMove;
    } else {
      final setup = Setup.parseFen(widget.fen ?? kInitialFEN);
      Position position;
      try {
        position = Chess.fromSetup(setup);
      } catch (_) {
        _legal = false;
        try {
          // A diagram that isn't a legal position (a misread square): shown as it is, to be edited.
          position = Chess.fromSetup(setup, ignoreImpossibleCheck: true);
        } catch (_) {
          position = Chess.initial;
        }
      }
      _bookPosition = position;
      _bookLastMove = null;
    }
  }

  GameData _gameData() {
    final prefs = ref.read(boardPreferencesProvider);
    final position = _position;
    return buildGameData(
      fen: position.fen,
      variant: Variant.standard,
      position: position,
      playerSide: position.isGameOver ? PlayerSide.none : PlayerSide.both,
      castlingMethod: prefs.castlingMethod,
      boardHighlights: prefs.boardHighlights,
      lastMove: _yourMoves.lastOrNull ?? _bookLastMove,
    );
  }

  void _positionChanged({bool animate = true}) {
    _board.updatePosition(_gameData(), animate: animate, resetPremove: true);
    if (_engineShown) _startEngine();
    setState(() {});
  }

  void _onMove(Move move) {
    final position = _position;
    final played = move is NormalMove ? position.normalizeMove(move) : move;
    if (!position.isLegal(played)) return;
    if (_guessing && _yourMoves.isEmpty) {
      _onGuess(played);
      return;
    }
    final (_, san) = position.makeSan(played);
    _yourMoves.add(played);
    _yourSans.add(san);
    _positionChanged();
  }

  /// [played] as a guess of the book's next move: the book's move is then shown on the board.
  void _onGuess(Move played) {
    final bookSan = widget.nextMove;
    if (bookSan == null || _guess != null) return;
    final bookMove = _bookPosition.parseSan(bookSan);
    final right = bookMove != null && bookMove == played;
    setState(() {
      _guess = (right: right, bookMove: bookSan);
      _guesses++;
      if (right) _guessesRight++;
    });
    // The book's move, whichever was played.
    if (bookMove != null) {
      _board.updatePosition(
        buildGameData(
          fen: _bookPosition.play(bookMove).fen,
          variant: Variant.standard,
          position: _bookPosition.play(bookMove),
          playerSide: PlayerSide.none,
          castlingMethod: ref.read(boardPreferencesProvider).castlingMethod,
          boardHighlights: ref.read(boardPreferencesProvider).boardHighlights,
          lastMove: bookMove,
        ),
      );
    }
  }

  void _backToTheBook() {
    _yourMoves.clear();
    _yourSans.clear();
    _positionChanged(animate: false);
  }

  void _takeBack() {
    if (_yourMoves.isEmpty) return;
    _yourMoves.removeLast();
    _yourSans.removeLast();
    _positionChanged(animate: false);
  }

  void _startEngine() {
    _stopEngine();
    final position = _position;
    setState(() => _eval = null);
    if (position.isGameOver) return;
    final evaluationContext = EvaluationContext(
      id: StringId('book-board-${widget.bookId}'),
      variant: Variant.standard,
      initialPosition: position,
    );
    final provider = positionEvaluatorProvider(evaluationContext);
    // Keeps the evaluator while the engine is shown.
    _evaluatorKeepAlive = ref.listenManual(provider, (_, _) {});
    final work = EvalWork(
      id: evaluationContext.id,
      variant: Variant.standard,
      threads: ref
          .read(engineBudgetProvider)
          .analysisThreads(ref.read(engineEvaluationPreferencesProvider).numEngineCores),
      searchTime: const Duration(seconds: 6),
      multiPv: 1,
      threatMode: false,
      initialPosition: position,
      steps: const IListConst([]),
    );
    _evalSubscription = ref.read(provider.notifier).evaluate(work).listen((result) {
      if (mounted) setState(() => _eval = result.$2);
    });
  }

  void _stopEngine() {
    unawaited(_evalSubscription?.cancel());
    _evalSubscription = null;
    _evaluatorKeepAlive?.close();
    _evaluatorKeepAlive = null;
  }

  /// The engine's best move in the position on the board, as SAN.
  String? _bestMove() {
    final uci = _eval?.pvs.firstOrNull?.moves.firstOrNull;
    if (uci == null) return null;
    final move = Move.parse(uci);
    final position = _position;
    if (move == null || !position.isLegal(move)) return null;
    return position.makeSan(move).$2;
  }

  /// Saves the book's position as a puzzle: the book's next move to find, or the engine's best move
  /// when the book doesn't go on. When it's already one, deletes it (undoing it).
  Future<void> _togglePuzzle({required bool made}) async {
    final bookTitle = widget.bookTitle;
    if (bookTitle == null || _makingPuzzle) return;
    final position = _bookPosition;
    final puzzles = ref.read(bookPuzzlesProvider);
    if (made) {
      await puzzles.delete(bookId: widget.bookId, position: position);
      if (mounted) showSnackBar(context, 'Puzzle removed.');
      return;
    }
    final line = widget.line;
    setState(() => _makingPuzzle = true);
    final Move? answer;
    if (widget.nextMove case final san?) {
      answer = position.parseSan(san);
    } else {
      _stopEngine();
      answer = await findBestMove(ref, position, id: 'book-puzzle-${widget.bookId}');
      if (mounted && _engineShown) _startEngine();
    }
    if (!mounted) return;
    if (answer == null || !position.isLegal(answer)) {
      setState(() => _makingPuzzle = false);
      showSnackBar(context, 'Could not find the move to play here.', type: SnackBarType.error);
      return;
    }
    // The moves to the position from the start, for a move of the text.
    final path = <String>[];
    if (line != null) {
      Position before = Chess.initial;
      for (final san in line) {
        final move = before.parseSan(san);
        if (move == null) break;
        path.add(move.uci);
        before = before.play(move);
      }
    }
    final saved = await puzzles.save(
      bookId: widget.bookId,
      position: position,
      answer: answer,
      title: bookTitle,
      where: widget.place ?? (line != null ? moveLabel(line) : 'diagram'),
      path: path,
    );
    if (!mounted) return;
    setState(() => _makingPuzzle = false);
    showSnackBar(
      context,
      saved
          ? 'Saved to your puzzles: it comes up in Training. Tap Puzzle again to undo.'
          : 'Sign in to keep puzzles.',
      type: saved ? SnackBarType.success : SnackBarType.info,
    );
  }

  /// The moves of the book and yours, as a PGN for the analysis board.
  String _pgn() {
    final line = widget.line;
    if (line != null) return _movetext(Chess.initial, [...line, ..._yourSans]);
    return '[SetUp "1"]\n[FEN "${_bookPosition.fen}"]\n\n${_movetext(_bookPosition, _yourSans)} *';
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final figurines = widget.figurines;
    String shown(String san) => figurines ? withFigurines(san) : san;
    final moveText = line == null
        ? (widget.label ?? '')
        : figurines
        ? withFigurines(moveLabel(line))
        : moveLabel(line);
    final size = math.min(
      MediaQuery.sizeOf(context).width * 0.72,
      MediaQuery.sizeOf(context).height * 0.38,
    );
    final scheme = ColorScheme.of(context);
    final settings = ref
        .watch(boardPreferencesProvider)
        .toBoardSettings(Variant.standard, appBrightness: Theme.of(context).brightness)
        .copyWith(enablePremoves: false, autoQueenPromotion: true);
    final bestMove = _bestMove();
    final puzzleMade =
        ref
            .watch(bookPuzzleIdsProvider(widget.bookId))
            .value
            ?.contains(bookPuzzleId(widget.bookId, _bookPosition.fen)) ??
        false;
    final bookLine = widget.bookLine;
    final board = KeyedSubtree(
      key: const ValueKey('book-board'),
      child: BoardWidget(
        size: widget.fullScreen
            ? math.min(
                MediaQuery.sizeOf(context).width - 24,
                MediaQuery.sizeOf(context).height * 0.5,
              )
            : size,
        orientation: widget.orientation,
        settings: settings,
        controller: _board,
        onMove: (move, {viaDragAndDrop}) => _onMove(move),
        shapes: {
          for (final square in widget.marked)
            Circle(color: scheme.error.withValues(alpha: 0.8), orig: square),
        },
      ),
    );
    final yourLine = [
      if (_yourSans.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Your line: ${shown(_movetext(_bookPosition, _yourSans))}',
                  key: const ValueKey('book-your-line'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SemanticIconButton(
                key: const ValueKey('book-take-back'),
                icon: const Icon(Icons.undo),
                semanticsLabel: 'Take back',
                onPressed: _takeBack,
              ),
              TextButton(
                key: const ValueKey('book-back-to-book'),
                onPressed: _backToTheBook,
                child: Text(widget.line == null ? 'Back to the diagram' : 'Back to the book'),
              ),
            ],
          ),
        ),
      if (_yourSans.isNotEmpty && bookLine.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
          child: Text(
            'The book went ${shown(_movetext(_bookPosition, bookLine))}',
            key: const ValueKey('book-book-line'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
    ];
    final engine = _engineShown
        ? TextButton(
            key: const ValueKey('book-engine'),
            onPressed: () {
              _stopEngine();
              setState(() => _engineShown = false);
            },
            child: Text(switch (_eval) {
              final eval? when eval.pvs.isNotEmpty =>
                '${eval.evalString}${bestMove == null ? '' : ' · ${shown(bestMove)}'}',
              _ => 'Thinking…',
            }),
          )
        : TextButton.icon(
            key: const ValueKey('book-show-engine'),
            icon: const Icon(Icons.memory, size: 18),
            label: const Text('Show engine'),
            onPressed: () {
              setState(() => _engineShown = true);
              _startEngine();
            },
          );
    final canPuzzle = widget.bookTitle != null && _legal && !_bookPosition.isGameOver;
    void togglePuzzle() => unawaited(_togglePuzzle(made: puzzleMade));
    void vsComputer() => Navigator.of(context).push(
      OfflineComputerGameScreen.buildRoute(
        initialVariant: Variant.standard,
        initialFen: _position.fen,
      ),
    );
    void analyse() => Navigator.of(context).push(
      AnalysisScreen.buildRoute(
        AnalysisOptions.pgn(
          id: StringId('book-${widget.bookId}'),
          orientation: widget.orientation,
          pgn: _pgn(),
          variant: Variant.standard,
          isComputerAnalysisAllowed: true,
          initialMoveCursor: (line?.length ?? 0) + _yourSans.length,
        ),
      ),
    );

    // A diagram opened: a screen of its own, as in the prototype.
    if (widget.fullScreen) {
      final status = widget.status;
      return Column(
        children: [
          if (status != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status.title,
                    key: const ValueKey('diagram-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: Mono.serif, fontSize: 21, height: 1.15),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status.subtitle,
                    key: const ValueKey('diagram-status'),
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          Center(child: board),
          ...yourLine,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                SemanticIconButton(
                  key: const ValueKey('book-board-previous'),
                  icon: const Icon(Icons.chevron_left),
                  semanticsLabel: 'Previous diagram',
                  onPressed: widget.onPrevious,
                ),
                SemanticIconButton(
                  key: const ValueKey('book-board-next'),
                  icon: const Icon(Icons.chevron_right),
                  semanticsLabel: 'Next diagram',
                  onPressed: widget.onNext,
                ),
                const Spacer(),
                ?widget.clock,
                engine,
              ],
            ),
          ),
          const Spacer(),
          if (widget.check case final check?)
            check
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Row(
                children: [
                  if (canPuzzle)
                    Expanded(
                      child: _BoardAction(
                        key: const ValueKey('book-make-puzzle'),
                        icon: puzzleMade ? Icons.check_circle : Icons.extension_outlined,
                        label: puzzleMade ? 'Puzzle saved' : 'Puzzle',
                        busy: _makingPuzzle,
                        done: puzzleMade,
                        onTap: _makingPuzzle ? null : togglePuzzle,
                      ),
                    ),
                  Expanded(
                    child: _BoardAction(
                      key: const ValueKey('book-analyse'),
                      icon: Icons.biotech,
                      label: 'Analyse',
                      onTap: analyse,
                    ),
                  ),
                  Expanded(
                    child: _BoardAction(
                      key: const ValueKey('book-vs-computer'),
                      icon: Icons.smart_toy_outlined,
                      label: 'vs computer',
                      onTap: vsComputer,
                    ),
                  ),
                  if (widget.onFix case final onFix?)
                    Expanded(
                      child: _BoardAction(
                        key: const ValueKey('diagram-edit'),
                        icon: Icons.edit_outlined,
                        label: 'Fix',
                        onTap: onFix,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    }

    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const SizedBox(height: 8),
            board,
            ...yourLine,
            if (_guessing)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  switch (_guess) {
                    (right: true, :final bookMove) => 'Right: ${shown(bookMove)}',
                    (right: false, :final bookMove) => 'The book plays ${shown(bookMove)}',
                    null when widget.nextMove == null => 'No next move in this line',
                    null => 'Your guess: play the next move',
                  },
                  key: const ValueKey('book-guess'),
                  style: Styles.bold,
                ),
              ),
            // Swiping the controls down closes the board, as ✕ does.
            GestureDetector(
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) > 300) widget.onClose();
              },
              child: Row(
                children: [
                  SemanticIconButton(
                    key: const ValueKey('book-board-close'),
                    icon: const Icon(Icons.close),
                    semanticsLabel: 'Close the board',
                    onPressed: widget.onClose,
                  ),
                  SemanticIconButton(
                    icon: const Icon(Icons.swap_vert),
                    semanticsLabel: 'Flip the board',
                    onPressed: widget.onFlip,
                  ),
                  Expanded(
                    child: Text(
                      moveText,
                      key: const ValueKey('book-board-move'),
                      textAlign: TextAlign.center,
                      style: Styles.bold,
                    ),
                  ),
                  SemanticIconButton(
                    key: const ValueKey('book-board-previous'),
                    icon: const Icon(Icons.chevron_left),
                    semanticsLabel: 'Previous move in the text',
                    onPressed: widget.onPrevious,
                  ),
                  SemanticIconButton(
                    key: const ValueKey('book-board-next'),
                    icon: const Icon(Icons.chevron_right),
                    semanticsLabel: 'Next move in the text',
                    onPressed: widget.onNext,
                  ),
                ],
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                TextButton.icon(
                  key: const ValueKey('book-guess-toggle'),
                  icon: Icon(_guessing ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
                  label: Text(
                    _guessing && _guesses > 0
                        ? 'Guess the move: $_guessesRight of $_guesses'
                        : 'Guess the move',
                  ),
                  onPressed: () {
                    _guessing = !_guessing;
                    _guess = null;
                    _yourMoves.clear();
                    _yourSans.clear();
                    _positionChanged(animate: false);
                  },
                ),
                engine,
                if (canPuzzle)
                  TextButton.icon(
                    key: const ValueKey('book-make-puzzle'),
                    icon: _makingPuzzle
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            puzzleMade ? Icons.check_circle : Icons.extension_outlined,
                            size: 18,
                          ),
                    label: Text(puzzleMade ? 'Puzzle saved' : 'Puzzle'),
                    onPressed: _makingPuzzle ? null : togglePuzzle,
                  ),
                TextButton.icon(
                  key: const ValueKey('book-vs-computer'),
                  icon: const Icon(Icons.smart_toy_outlined, size: 18),
                  label: const Text('vs computer'),
                  onPressed: vsComputer,
                ),
                TextButton.icon(
                  key: const ValueKey('book-analyse'),
                  icon: const Icon(Icons.biotech, size: 18),
                  label: const Text('Analyse'),
                  onPressed: analyse,
                ),
              ],
            ),
            ?widget.details,
            const Divider(height: 1),
          ],
        ),
      ),
    );
  }
}

/// An action of a full screen board: an icon above its label, as the prototype's action bar.
class const _BoardAction({
  required final IconData icon,
  required final String label,
  required final VoidCallback? onTap,
  final bool busy = false,
  final bool done = false,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final color = done ? scheme.primary : scheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(icon, color: color),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
