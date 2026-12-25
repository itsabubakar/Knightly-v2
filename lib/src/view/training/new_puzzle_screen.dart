import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/training/puzzle_analysis.dart';
import 'package:lichess_mobile/src/view/training/your_puzzles_screen.dart';
import 'package:lichess_mobile/src/widgets/board.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// Where the solution of a new puzzle comes from.
enum _Solution() {
  given,
  engine,
  mine,
}

/// A position made a puzzle: its solution (the engine's best move, or the move the user plays on the
/// board, e.g. Chess Tempo's or a book's answer) and where it comes from. Saved under Your puzzles,
/// Imported, it comes back with the other puzzles by spaced repetition.
///
/// With [source], an imported puzzle is edited: saving it again replaces it (same position).
///
/// With [answer], the position comes with its solution (e.g. a Chess Tempo problem shared with its
/// moves): kept as it is, even when it only holds the balance, unless the user picks another. Its
/// [line] (the rest of the solution) and [setup] (the opponent's move played first) make the puzzle
/// play out as it was structured. The setup stays whatever the solution.
class const NewPuzzleScreen({
  required final String fen,
  final PuzzleSource? source,
  final PuzzleSetup? setup,
  final Move? answer,
  final IList<String> line = const IListConst([]),
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({
    required String fen,
    PuzzleSource? source,
    PuzzleSetup? setup,
    Move? answer,
    IList<String> line = const IListConst([]),
  }) => buildScreenRoute(
    screen: NewPuzzleScreen(fen: fen, source: source, setup: setup, answer: answer, line: line),
  );

  @override
  ConsumerState<NewPuzzleScreen> createState() => _NewPuzzleScreenState();
}

class _NewPuzzleScreenState() extends ConsumerState<NewPuzzleScreen> {
  /// The position, null when it isn't a legal one.
  late final Position? _position = () {
    try {
      return Chess.fromSetup(Setup.parseFen(widget.fen));
    } catch (_) {
      return null;
    }
  }();

  late final ChessboardController _board;
  late _Solution _solution = widget.answer != null ? _Solution.given : _Solution.engine;
  late PuzzleSource _source = widget.source ?? PuzzleSource.other;

  /// The engine's best move, once found; whether it's being looked for.
  Move? _engineMove;
  bool _finding = false;

  /// The move the user played as the solution.
  Move? _myMove;
  bool _saving = false;

  Move? get _answer => switch (_solution) {
    _Solution.given => widget.answer,
    _Solution.engine => _engineMove,
    _Solution.mine => _myMove,
  };

  @override
  void initState() {
    super.initState();
    _board = ChessboardController(game: _gameData());
    // After the first frame: starting the engine changes its provider, not allowed while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_findEngineMove());
    });
  }

  @override
  void dispose() {
    _board.dispose();
    super.dispose();
  }

  GameData _gameData() {
    final prefs = ref.read(boardPreferencesProvider);
    final position = _position ?? Chess.initial;
    return buildGameData(
      fen: position.fen,
      variant: Variant.standard,
      position: position,
      playerSide: _position == null || _solution != _Solution.mine || _myMove != null
          ? PlayerSide.none
          : PlayerSide.both,
      castlingMethod: prefs.castlingMethod,
      boardHighlights: prefs.boardHighlights,
    );
  }

  void _boardChanged() => _board.updatePosition(_gameData(), animate: false, resetPremove: true);

  Future<void> _findEngineMove() async {
    final position = _position;
    if (position == null || position.isGameOver) return;
    setState(() => _finding = true);
    final move = await findBestMove(
      ref,
      position,
      id: 'new-puzzle',
      searchTime: const Duration(seconds: 6),
    );
    if (!mounted) return;
    setState(() {
      _finding = false;
      _engineMove = move;
    });
  }

  void _onMove(Move move) {
    final position = _position;
    if (position == null || _solution != _Solution.mine || _myMove != null) return;
    final played = move is NormalMove ? position.normalizeMove(move) : move;
    if (!position.isLegal(played)) return;
    setState(() => _myMove = played);
    _boardChanged();
  }

  Future<void> _save() async {
    final position = _position;
    final answer = _answer;
    if (position == null || answer == null) return;
    setState(() => _saving = true);
    final saved = await ref
        .read(importedPuzzlesProvider)
        .save(
          position: position,
          answer: answer,
          source: _source,
          setup: widget.setup,
          // The rest of the solution only goes with its first move.
          line: _solution == _Solution.given ? widget.line : const IListConst([]),
        );
    if (!mounted) return;
    if (!saved) {
      setState(() => _saving = false);
      showSnackBar(context, 'Sign in to keep puzzles.');
      return;
    }
    await Navigator.of(context)
        .pushReplacement(PuzzleSavedScreen.buildRoute(count: 1, source: _source));
  }

  /// Analyses the position, the shared solution hidden in the moves; the puzzle can be saved from
  /// the board, and then this screen goes too.
  Future<void> _analyse(Position position) async {
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final saved = await navigator.push(
      PuzzleToAnalyse(
        position: position,
        source: _source,
        setup: widget.setup,
        answer: widget.answer,
        line: widget.line,
        fromNewPuzzle: true,
      ).route(),
    );
    if (saved == true && route != null && route.isActive) navigator.removeRoute(route);
  }

  /// [move] as SAN with its number: "1. Bxh7+", "23… Qd4".
  String _label(Position position, Move move) {
    final san = position.makeSan(move).$2;
    return position.turn == Side.white
        ? '${position.fullmoves}. $san'
        : '${position.fullmoves}… $san';
  }

  @override
  Widget build(BuildContext context) {
    final position = _position;
    final scheme = ColorScheme.of(context);
    final settings = ref
        .watch(boardPreferencesProvider)
        .toBoardSettings(Variant.standard, appBrightness: Theme.of(context).brightness)
        .copyWith(enablePremoves: false, autoQueenPromotion: true);
    final size = math.min(
      MediaQuery.sizeOf(context).width - 32,
      MediaQuery.sizeOf(context).height * 0.45,
    );
    final answer = _answer;
    return PlatformScaffold(
      appBar: const PlatformAppBar(title: Text('New puzzle')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  position == null
                      ? 'Not a legal position'
                      : position.turn == Side.white
                      ? 'White to play'
                      : 'Black to play',
                  key: const ValueKey('new-puzzle-title'),
                  style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
                ),
                Text(
                  position == null
                      ? 'Go back and fix the position.'
                      : position.isGameOver
                      ? 'The game is over in this position: there is no move to find.'
                      : "What's the move to find?",
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Center(
            child: BoardWidget(
              size: size,
              orientation: position?.turn ?? Side.white,
              settings: settings,
              controller: _board,
              onMove: (move, {viaDragAndDrop}) => _onMove(move),
              shapes: {
                // Only the user's own answer: the engine's stays hidden, so that the puzzle is still
                // one to solve when it comes back.
                if (_solution == _Solution.mine)
                  if (answer case NormalMove(:final from, :final to))
                    Arrow(color: Mono.good, orig: from, dest: to),
              },
            ),
          ),
          if (position != null && !position.isGameOver) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: SegmentedButton<_Solution>(
                key: const ValueKey('new-puzzle-solution'),
                showSelectedIcon: false,
                segments: [
                  if (widget.answer != null)
                    ButtonSegment(
                      value: _Solution.given,
                      label: Text(
                        widget.source == PuzzleSource.chessTempo ? "Chess Tempo's" : 'As shared',
                      ),
                    ),
                  ButtonSegment(
                    value: _Solution.engine,
                    label: Text(widget.answer != null ? "Engine's" : "The engine's move"),
                  ),
                  ButtonSegment(
                    value: _Solution.mine,
                    label: Text(widget.answer != null ? 'Mine' : 'Play it myself'),
                  ),
                ],
                selected: {_solution},
                onSelectionChanged: (values) {
                  setState(() => _solution = values.first);
                  _boardChanged();
                },
              ),
            ),
            if (_solution == _Solution.engine && _finding)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: LinearProgressIndicator(),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      switch (_solution) {
                        _Solution.given when widget.line.isNotEmpty =>
                          'The shared solution: ${widget.line.length ~/ 2 + 1} moves to find, the '
                              "opponent's replies played for you. Hidden, so you still have it to find.",
                        _Solution.given => 'The shared solution, kept even if it only holds the balance. Hidden, so you still have it to find.',
                        _Solution.engine when _finding =>
                          'Stockfish is working out the solution, on the phone…',
                        _Solution.engine when _engineMove == null => 'The engine found no move.',
                        _Solution.engine => 'Solution ready. Hidden, so you still have it to find when it comes back.',
                        _Solution.mine when _myMove == null =>
                          'Play the move to find on the board: from Chess Tempo, a book…',
                        _Solution.mine => '${_label(position, _myMove!)} · your answer',
                      },
                      key: const ValueKey('new-puzzle-answer'),
                      style: Styles.bold,
                    ),
                  ),
                  if (_solution == _Solution.mine && _myMove != null)
                    TextButton(
                      key: const ValueKey('new-puzzle-undo'),
                      onPressed: () {
                        setState(() => _myMove = null);
                        _boardChanged();
                      },
                      child: const Text('Undo'),
                    ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Text('From', style: Styles.sectionTitle),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final source in PuzzleSource.values)
                    ChoiceChip(
                      key: ValueKey('new-puzzle-from-${source.name}'),
                      label: Text(source.label),
                      selected: _source == source,
                      onSelected: (_) => setState(() => _source = source),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('new-puzzle-analyse'),
                      onPressed: _saving ? null : () => unawaited(_analyse(position)),
                      child: const Text('Analyse'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('new-puzzle-save'),
                      onPressed: answer == null || _saving ? null : () => unawaited(_save()),
                      child: const Text('Save puzzle'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// After saving puzzles: when they come back, and how many the user has.
class const PuzzleSavedScreen({
  required final int count,
  required final PuzzleSource source,
  super.key,
}) extends ConsumerWidget {
  static Route<void> buildRoute({required int count, required PuzzleSource source}) =>
      buildScreenRoute(
        screen: PuzzleSavedScreen(count: count, source: source),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final puzzles = ref.watch(yourPuzzlesProvider).value;
    final total = puzzles?.byKind.values.fold(0, (n, c) => n + c.total);
    final fromSource = puzzles?.imported.where((card) => card.sourceId == source.name).length;
    final due = puzzles?.toReview.length;
    return PlatformScaffold(
      appBar: PlatformAppBar(
        leading: IconButton(
          key: const ValueKey('puzzle-saved-close'),
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const SizedBox.shrink(),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 30, 16, 16),
        children: [
          Text(
            count == 1 ? 'Saved.' : '$count puzzles saved.',
            key: const ValueKey('puzzle-saved-title'),
            style: const TextStyle(fontFamily: Mono.serif, fontSize: 34),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 0, 18),
            child: Text(
              'They come back with your reviews. Get one right and it comes back less often; miss '
              'it and it comes back the same day.',
              style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
            ),
          ),
          Row(
            children: [
              for (final (value, label) in [
                (total, 'your puzzles'),
                (fromSource, 'from ${source.label}'),
                (due, 'to review'),
              ])
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value?.toString() ?? '–',
                        style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
                      ),
                      Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('puzzle-saved-see'),
            onPressed: () => Navigator.of(context).pushReplacement(YourPuzzlesScreen.buildRoute()),
            child: const Text('See my puzzles'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('puzzle-saved-done'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
