import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/book/book_board_panel.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:material_ui/material_ui.dart';

/// Knightly: a position to make a puzzle of, analysed first (a Chess Tempo problem shared, a
/// position from a picture). Its solution comes along on the analysis board, hidden until the user
/// shows it, and a strip on top saves the puzzle from there: either way leads to both.
class const PuzzleToAnalyse({
  required final Position position,
  final PuzzleSource? source,

  /// The opponent's move played first: the board starts before it, as Chess Tempo shows it.
  final PuzzleSetup? setup,

  /// The shared solution: its first move, then the rest as UCI.
  final Move? answer,
  final IList<String> line = const IListConst([]),

  /// Opened from the New puzzle screen: saving replaces it too.
  final bool fromNewPuzzle = false,
}) {
  String get _sourceLabel => source?.label ?? 'This position';

  /// What the strip says: "New puzzle · Chess Tempo", "Chess Tempo · with its solution".
  String get label => fromNewPuzzle
      ? source == null
            ? 'New puzzle'
            : 'New puzzle · $_sourceLabel'
      : answer != null
      ? '$_sourceLabel · with its solution'
      : _sourceLabel;

  String get saveLabel => fromNewPuzzle ? 'Save puzzle' : 'Make it a puzzle';

  /// Whose solution the shared one is: "Chess Tempo's".
  String get givenLabel => source == PuzzleSource.chessTempo ? "Chess Tempo's" : 'The shared';

  AnalysisOptions get options {
    final setup = this.setup;
    final start = setup == null ? position : Chess.fromSetup(Setup.parseFen(setup.fen));
    final setupSan = setup == null ? '' : start.makeSan(Move.parse(setup.move)!).$2;
    return AnalysisOptions.pgn(
      id: const StringId('puzzle-to-analyse'),
      orientation: position.turn,
      pgn: '[SetUp "1"]\n[FEN "${start.fen}"]\n\n$setupSan *',
      initialMoveCursor: setup == null ? null : 1,
      variant: Variant.standard,
      isComputerAnalysisAllowed: true,
    );
  }

  /// Where the puzzle starts on the board: after the setup move.
  UciPath get rootPath => switch (setup) {
    final setup? => UciPath.fromUciMoves([setup.move]),
    null => UciPath.empty,
  };

  /// The shared solution, all its moves.
  List<Move> get solution => [?answer, for (final uci in line) ?Move.parse(uci)];

  Route<dynamic> route() => AnalysisScreen.buildRoute(options, puzzle: this);
}

/// [moves] from [position] in SAN, numbered: "1.Bxh7+ Kxh7 2.Ng5+", "23…Qd4 24.Rf1".
String sanLine(Position position, Iterable<Move> moves) {
  final parts = <String>[];
  var current = position;
  for (final move in moves) {
    if (!current.isLegal(move)) break;
    final (next, san) = current.makeSan(move);
    if (current.turn == Side.white) {
      parts.add('${current.fullmoves}.$san');
    } else {
      parts.add(parts.isEmpty ? '${current.fullmoves}…$san' : san);
    }
    current = next;
  }
  return parts.join(' ');
}

/// Which solution the saved puzzle gets.
enum PuzzleSolutionChoice() {
  given,
  board,
  engine,
}

/// The analysis board's strip for [puzzle]: what it is, Save puzzle, and the solution hidden until
/// Show.
class const PuzzleAnalysisHost({
  required final PuzzleToAnalyse puzzle,
  required final AnalysisOptions options,
  required final Widget child,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<PuzzleAnalysisHost> createState() => _PuzzleAnalysisHostState();
}

class _PuzzleAnalysisHostState() extends ConsumerState<PuzzleAnalysisHost> {
  bool _shown = false;
  bool _saving = false;

  PuzzleToAnalyse get _puzzle => widget.puzzle;

  /// Plays the shared solution from the puzzle's start, as the main line, and goes back to where
  /// the user was.
  void _show() {
    final provider = analysisControllerProvider(widget.options);
    final controller = ref.read(provider.notifier);
    final back = ref.read(provider).value?.currentPath;
    if (back == null) return;
    controller.userJump(_puzzle.rootPath);
    for (final move in _puzzle.solution) {
      controller.onUserMove(move);
    }
    final end = ref.read(provider).requireValue.currentPath;
    controller.promoteVariation(end, true);
    controller.userJump(back);
    setState(() => _shown = true);
  }

  /// The line the board is on, from the puzzle's start: null when it's elsewhere.
  List<Move>? _boardLine() {
    final state = ref.read(analysisControllerProvider(widget.options)).value;
    if (state == null) return null;
    final root = _puzzle.rootPath;
    if (!state.currentPath.contains(root) || state.currentPath.size <= root.size) return null;
    return [
      for (final branch in state.root.branchesOn(state.currentPath).skip(root.size))
        branch.sanMove.move,
    ];
  }

  Future<void> _save() async {
    final position = _puzzle.position;
    final given = _puzzle.solution;
    final board = _boardLine();
    final sameAsGiven =
        board != null &&
        board.length <= given.length &&
        [for (var i = 0; i < board.length; i++) board[i].uci == given[i].uci].every((s) => s);
    final choice = await showAdaptiveBottomSheet<PuzzleSolutionChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => PuzzleSaveSheet(
        saveLabel: _puzzle.saveLabel,
        given: given.isEmpty ? null : (label: _puzzle.givenLabel, line: sanLine(position, given)),
        board: board == null || sameAsGiven ? null : sanLine(position, board),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _saving = true);
    final (Move? answer, Iterable<String> line) = switch (choice) {
      .given => (_puzzle.answer, _puzzle.line),
      .board => (board!.first, board.skip(1).map((m) => m.uci)),
      .engine => (
        await findBestMove(
          ref,
          position,
          id: 'puzzle-to-analyse',
          searchTime: const Duration(seconds: 6),
        ),
        const <String>[],
      ),
    };
    if (!mounted) return;
    if (answer == null) {
      setState(() => _saving = false);
      showSnackBar(context, 'The engine found no move.');
      return;
    }
    final source = _puzzle.source ?? PuzzleSource.other;
    final saved = await ref
        .read(importedPuzzlesProvider)
        .save(position: position, answer: answer, source: source, setup: _puzzle.setup, line: line);
    if (!mounted) return;
    if (!saved) {
      setState(() => _saving = false);
      showSnackBar(context, 'Sign in to keep puzzles.');
      return;
    }
    // The New puzzle screen below goes too: it's saved.
    await Navigator.of(context)
        .pushReplacement(PuzzleSavedScreen.buildRoute(count: 1, source: source), result: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    const compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Column(
      children: [
        Container(
          key: const ValueKey('analysis-puzzle-strip'),
          padding: const EdgeInsets.fromLTRB(16.0, 4.0, 4.0, 4.0),
          color: scheme.primary.withValues(alpha: 0.16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _puzzle.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.0, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('analysis-save-puzzle'),
                    onPressed: _saving ? null : () => unawaited(_save()),
                    style: compact,
                    child: Text(_saving ? 'Saving…' : _puzzle.saveLabel),
                  ),
                ],
              ),
              if (_puzzle.answer != null && !_shown)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_puzzle.givenLabel} solution is in the moves, hidden',
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('analysis-show-solution'),
                      onPressed: _show,
                      style: compact,
                      child: const Text('Show'),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}

/// Saving a puzzle from the analysis board: which solution, the shared one, the line on the board
/// or the engine's.
class const PuzzleSaveSheet({
  required final String saveLabel,

  /// The shared solution: whose, and its moves.
  final ({String label, String line})? given,

  /// The line the board is on, when it isn't the shared one.
  final String? board,
  super.key,
}) extends StatefulWidget {
  @override
  State<PuzzleSaveSheet> createState() => _PuzzleSaveSheetState();
}

class _PuzzleSaveSheetState() extends State<PuzzleSaveSheet> {
  late PuzzleSolutionChoice _choice = widget.given != null
      ? .given
      : widget.board != null
      ? .board
      : .engine;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Save puzzle', style: TextStyle(fontFamily: Mono.serif, fontSize: 21)),
            const SizedBox(height: 10),
            Text(
              'SOLUTION',
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
            RadioGroup<PuzzleSolutionChoice>(
              groupValue: _choice,
              onChanged: (value) => setState(() => _choice = value ?? _choice),
              child: Column(
                children: [
                  for (final (choice, title, subtitle) in [
                    if (widget.given case final given?)
                      (PuzzleSolutionChoice.given, given.label, given.line),
                    if (widget.board case final board?)
                      (PuzzleSolutionChoice.board, 'Your line on the board', board),
                    (PuzzleSolutionChoice.engine, "Engine's", 'Worked out on the phone'),
                  ])
                    RadioListTile<PuzzleSolutionChoice>(
                      key: ValueKey('puzzle-save-${choice.name}'),
                      value: choice,
                      contentPadding: EdgeInsets.zero,
                      title: Text(title),
                      subtitle: Text(
                        subtitle,
                        style: TextStyle(
                          fontFamily: choice == .engine ? null : Mono.mono,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('puzzle-save-confirm'),
              onPressed: () => Navigator.of(context).pop(_choice),
              child: Text(widget.saveLabel),
            ),
          ],
        ),
      ),
    );
  }
}
