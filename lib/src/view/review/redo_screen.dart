import 'dart:async';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/game/game_board_params.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/review/weekly_review.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/sound_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/review/review_widgets.dart';
import 'package:lichess_mobile/src/widgets/game_layout.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// A position of the week redone: whether it was found the first time, and whether a wrong answer
/// was the game's move again.
typedef RedoResult = ({String cardId, bool right, bool sameMove});

/// [eval] (White's) from [side]'s point of view: "+0.6", "−0.2", "#3", "#−2".
String redoEvalLabel(CardEval eval, Side side) {
  final sign = side == Side.white ? 1 : -1;
  if (eval.mate case final mate?) {
    return mate * sign > 0 ? '#${mate.abs()}' : '#−${mate.abs()}';
  }
  final pawns = (eval.cp ?? 0) * sign / 100;
  final text = pawns.abs().toStringAsFixed(1);
  return pawns < 0 && text != '0.0' ? '−$text' : '+$text';
}

/// The SAN of [uci] in [position], or the UCI when it isn't legal there.
String _san(Position position, String uci) {
  final move = Move.parse(uci);
  if (move == null || !position.isLegal(move)) return uci;
  return position.makeSan(move).$2;
}

/// Where a position of the redo stands.
enum _Stage() {
  /// Waiting for a move: nothing gives the answer away.
  waiting,

  /// A wrong move: what it leads to (its evaluation, the opponent's answer), then try again.
  wrong,

  /// The answer shown: the best move as an arrow.
  revealed,

  /// The best move (or one nearly as good) played.
  solved,
}

/// Step 4 of the weekly review: the week's mistakes as positions to find the move in, one after
/// the other.
///
/// Nothing gives the answer away: no tag, no note, no evaluation. A wrong move isn't corrected: it
/// is played on the board with its evaluation and the opponent's best answer, then the user tries
/// again, or asks for the answer. Once answered, the best move, the swing in the game, and the
/// user's note on the move show. [onAnswered] is called once per position, with whether it was
/// found the first time.
class const RedoScreen({
  required final IList<String> cardIds,

  /// The games of the week, for where each position comes from.
  required final IList<WeekGame> games,

  /// The step of the review, and its label: "4 of 6 · Redo".
  required final int step,
  required final String stepLabel,
  required final ValueChanged<RedoResult> onAnswered,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({
    required IList<String> cardIds,
    required IList<WeekGame> games,
    required int step,
    required String stepLabel,
    required ValueChanged<RedoResult> onAnswered,
  }) => buildScreenRoute(
    screen: RedoScreen(
      cardIds: cardIds,
      games: games,
      step: step,
      stepLabel: stepLabel,
      onAnswered: onAnswered,
    ),
  );

  @override
  ConsumerState<RedoScreen> createState() => _RedoScreenState();
}

class _RedoScreenState() extends ConsumerState<RedoScreen> {
  /// The positions, in order; null while loading.
  List<TrainingCard>? _cards;
  int _index = 0;
  _Stage _stage = _Stage.waiting;

  /// Whether the current position was answered wrong (or its answer shown).
  bool _failed = false;

  /// The move played: the wrong one, or the right one once found.
  Move? _played;

  /// What the wrong move leads to, once the engine has looked; [_checking] meanwhile.
  MoveOutcome? _outcome;
  bool _checking = false;

  /// The opponent's answer to the wrong move, shown on the board.
  Move? _reply;
  Timer? _replyTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _replyTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final userId = ref.read(authControllerProvider)?.user.id;
    if (userId == null) {
      setState(() => _cards = []);
      return;
    }
    final db = await ref.read(knightlyDatabaseProvider.future);
    final cards = await readTrainingCards(db, userId, ids: widget.cardIds);
    if (mounted) setState(() => _cards = cards.toList());
  }

  TrainingCard? get _card {
    final cards = _cards;
    return cards == null || _index >= cards.length ? null : cards[_index];
  }

  bool _isRight(TrainingCard card, Position position, Move move) {
    if (move.uci == card.answer || card.alsoRight.contains(move.uci)) return true;
    // Castling given as the king onto the rook, or two squares: the same move.
    final answer = Move.parse(card.answer);
    if (answer is! NormalMove || move is! NormalMove || !position.isLegal(move)) return false;
    return position.normalizeMove(move) == position.normalizeMove(answer);
  }

  /// Counts the position as missed, once.
  void _fail(TrainingCard card, {Move? played}) {
    if (_failed) return;
    _failed = true;
    unawaited(ref.read(trainingReviewsProvider).record(card, correct: false));
    widget.onAnswered((
      cardId: card.id,
      right: false,
      sameMove: played != null && played.uci == card.played,
    ));
  }

  void _onMove(TrainingCard card, Position position, Move move) {
    final sound = ref.read(soundServiceProvider);
    if (_isRight(card, position, move)) {
      unawaited(sound.play(Sound.confirmation));
      if (!_failed) {
        unawaited(ref.read(trainingReviewsProvider).record(card, correct: true));
        widget.onAnswered((cardId: card.id, right: true, sameMove: false));
      }
      setState(() {
        _stage = _Stage.solved;
        _played = move;
      });
      return;
    }
    unawaited(sound.play(Sound.error));
    _fail(card, played: move);
    setState(() {
      _stage = _Stage.wrong;
      _played = move;
      _outcome = null;
      _reply = null;
      _checking = true;
    });
    final index = _index;
    final started = DateTime.now();
    unawaited(
      ref.read(mistakePuzzleServiceProvider).outcomeOf(card.fen, move).then((outcome) {
        if (!mounted || _index != index || _stage != _Stage.wrong || _played != move) return;
        setState(() {
          _outcome = outcome;
          _checking = false;
        });
        final reply = outcome?.reply == null ? null : Move.parse(outcome!.reply!);
        if (reply == null) return;
        // The answer comes after a beat, as from an opponent.
        final wait = const Duration(milliseconds: 600) - DateTime.now().difference(started);
        _replyTimer?.cancel();
        _replyTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
          if (!mounted || _index != index || _stage != _Stage.wrong || _played != move) return;
          final afterWrong = position.play(move);
          if (!afterWrong.isLegal(reply)) return;
          final san = afterWrong.makeSan(reply).$2;
          unawaited(sound.play(san.contains('x') ? Sound.capture : Sound.move));
          setState(() => _reply = reply);
        });
      }),
    );
  }

  void _tryAgain() {
    _replyTimer?.cancel();
    setState(() {
      _stage = _Stage.waiting;
      _played = null;
      _outcome = null;
      _reply = null;
      _checking = false;
    });
  }

  void _showAnswer(TrainingCard card) {
    _replyTimer?.cancel();
    _fail(card);
    setState(() {
      _stage = _Stage.revealed;
      _played = null;
      _reply = null;
      _checking = false;
    });
  }

  void _next() {
    final cards = _cards;
    if (cards == null) return;
    if (_index + 1 >= cards.length) {
      ref.invalidate(trainingSummaryProvider);
      Navigator.of(context).pop();
      return;
    }
    _replyTimer?.cancel();
    setState(() {
      _index++;
      _stage = _Stage.waiting;
      _failed = false;
      _played = null;
      _outcome = null;
      _reply = null;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    final card = _card;
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    return PlatformScaffold(
      extendBodyBehindAppBar: false,
      appBar: PlatformAppBar(
        borderless: true,
        actions: [
          ReviewStepLabel(
            cards == null || cards.isEmpty
                ? widget.stepLabel
                : '${widget.stepLabel} · ${_index + 1} of ${cards.length}',
          ),
        ],
      ),
      body: switch ((cards, card)) {
        (null, _) => const Center(child: CircularProgressIndicator.adaptive()),
        (_, null) => const Center(child: Text('No positions to redo.')),
        (_, final card?) => SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14.0, 4.0, 14.0, 8.0),
                child: ReviewProgress(step: widget.step),
              ),
              Expanded(
                child: Builder(
                  builder: (context) {
                    final position = Chess.fromSetup(Setup.parseFen(card.fen));
                    final side = card.orientation;
                    final pathLast = card.path.isNotEmpty ? Move.parse(card.path.last) : null;
                    final answer = Move.parse(card.answer);
                    final played = _played;
                    final game = widget.games.where((g) => g.id.value == card.sourceId).firstOrNull;
                    final moveNumber = card.path.length ~/ 2 + 1;
                    final gameMove = card.played == null ? null : _san(position, card.played!);
                    final bestSan = _san(position, card.answer);
                    final cardMove = mistakeCardMove(card);
                    ref.watch(tagListProvider);
                    final tagList = ref.read(tagListProvider.notifier);
                    final tags = [
                      for (final g
                          in ref.watch(reviewedGamesProvider).value ?? const <ReviewedGame>[])
                        if (g.info.gameId.value == cardMove?.gameId)
                          for (final t in g.tags)
                            if (t.ply == cardMove?.ply) tagList.byId(t.tagId)?.label ?? t.tagId,
                    ];
                    final note = _stage == _Stage.revealed || _stage == _Stage.solved
                        ? cardMove == null || card.played == null
                              ? null
                              : ref
                                    .watch(
                                      moveNoteProvider((
                                        gameId: cardMove.gameId,
                                        moves: [...card.path, card.played!].join(' '),
                                      )),
                                    )
                                    .value
                        : null;
                    final swing = card.beforeEval != null && card.playedEval != null
                        ? '${redoEvalLabel(card.beforeEval!, side)} → '
                              '${redoEvalLabel(card.playedEval!, side)}'
                        : null;

                    final GameBoardParams board;
                    ISet<Shape>? shapes;
                    switch (_stage) {
                      case _Stage.waiting:
                        board = GameBoardParams.interactive(
                          variant: .standard,
                          position: position,
                          playerSide: side == Side.white ? PlayerSide.white : PlayerSide.black,
                          lastMove: pathLast,
                          onMove: (move, {viaDragAndDrop}) => _onMove(card, position, move),
                        );
                      case _Stage.wrong:
                        final afterWrong = position.play(played!);
                        final reply = _reply;
                        board = GameBoardParams.readonly(
                          variant: .standard,
                          position: reply == null ? afterWrong : afterWrong.play(reply),
                          lastMove: reply ?? played,
                        );
                      case _Stage.revealed:
                        board = GameBoardParams.readonly(
                          variant: .standard,
                          position: position,
                          lastMove: pathLast,
                        );
                        if (answer is NormalMove) {
                          shapes = ISet({
                            Arrow(color: scheme.primary, orig: answer.from, dest: answer.to),
                          });
                        }
                      case _Stage.solved:
                        board = GameBoardParams.readonly(
                          variant: .standard,
                          position: position.play(played!),
                          lastMove: played,
                        );
                    }

                    final (String heading, String detail) = switch (_stage) {
                      _Stage.waiting => (
                        '${side == Side.white ? 'White' : 'Black'} to play · find the best move',
                        [
                          if (game != null)
                            'From vs ${game.opponent} · ${DateFormat.EEEE().format(game.playedAt)}'
                          else
                            'From ${card.title}',
                          'move $moveNumber',
                        ].join(' · '),
                      ),
                      _Stage.wrong => (
                        'Not this one',
                        played!.uci == card.played
                            ? 'You played $gameMove again · try another move'
                            : 'You played ${_san(position, played.uci)} · try another move',
                      ),
                      _Stage.revealed => (
                        'Not this time',
                        [
                          if (gameMove != null) 'You played $gameMove in the game',
                          if (tags.isNotEmpty) 'tagged ${tags.join(', ')}',
                        ].join(' · '),
                      ),
                      _Stage.solved => (
                        _failed ? 'Found it, the second time' : 'Found it',
                        _failed
                            ? 'It comes back in Training'
                            : played!.uci != card.answer
                            ? 'Nearly as strong as the best move'
                            : [
                                if (gameMove != null) 'You played $gameMove in the game',
                                if (tags.isNotEmpty) 'tagged ${tags.join(', ')}',
                              ].join(' · '),
                      ),
                    };

                    final outcome = _outcome;
                    final replySan = _reply == null || played == null
                        ? null
                        : _san(position.play(played), _reply!.uci);

                    final noteBox = note == null
                        ? null
                        : Container(
                            key: const ValueKey('redo-note'),
                            margin: const EdgeInsets.fromLTRB(14.0, 10.0, 14.0, 0.0),
                            padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 12.0),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLow,
                              border: Border(left: BorderSide(color: scheme.primary, width: 2.0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'YOUR NOTE ON THIS MOVE',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.4,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 4.0),
                                Text(
                                  '"$note"',
                                  style: TextStyle(
                                    fontFamily: Mono.serif,
                                    fontSize: 15,
                                    height: 1.35,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          );
                    return GameLayout(
                      key: ValueKey(card.id),
                      orientation: side,
                      boardParams: board,
                      shapes: shapes,
                      topTable: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              heading,
                              key: const ValueKey('redo-heading'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: Mono.serif,
                                fontSize: 19,
                                height: 1.15,
                                fontWeight: FontWeight.w500,
                                color: scheme.onSurface,
                              ),
                            ),
                            if (detail.isNotEmpty) Text(detail, style: muted),
                            const SizedBox(height: 10.0),
                          ],
                        ),
                      ),
                      bottomTable: LayoutBuilder(
                        builder: (context, constraints) => Column(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 30.0,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14.0),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: switch (_stage) {
                                        _Stage.waiting => Text(
                                          'Your tag and note are hidden until you answer',
                                          style: muted,
                                        ),
                                        _Stage.wrong => Text.rich(
                                          key: const ValueKey('redo-wrong-eval'),
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: _san(position, played!.uci),
                                                style: TextStyle(
                                                  color: scheme.onSurface,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              TextSpan(
                                                text: switch ((outcome, _checking)) {
                                                  (final o?, _) =>
                                                    ' · ${redoEvalLabel(o.eval, side)}',
                                                  (null, true) => ' · checking…',
                                                  (null, false) => '',
                                                },
                                              ),
                                              if (replySan != null)
                                                TextSpan(text: ' · they answer $replySan'),
                                            ],
                                          ),
                                          style: muted,
                                        ),
                                        _Stage.revealed || _Stage.solved => Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: bestSan,
                                                style: TextStyle(
                                                  color: scheme.onSurface,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              const TextSpan(text: ' · the best move'),
                                            ],
                                          ),
                                          style: muted,
                                        ),
                                      },
                                    ),
                                    if (swing != null &&
                                        _stage != _Stage.waiting &&
                                        _stage != _Stage.wrong)
                                      Text(
                                        swing,
                                        style: TextStyle(
                                          fontFamily: Mono.mono,
                                          fontSize: 12.5,
                                          color: scheme.onSurface,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            // The note scrolls in the space left above the buttons, which never
                            // cover it (in landscape, the table has all the height it needs).
                            if (noteBox != null)
                              if (constraints.hasBoundedHeight)
                                Flexible(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.only(bottom: 8.0),
                                    child: noteBox,
                                  ),
                                )
                              else
                                noteBox,
                          ],
                        ),
                      ),
                      userActionsBar: Padding(
                        padding: const EdgeInsets.fromLTRB(14.0, 8.0, 14.0, 12.0),
                        child: Row(
                          children: [
                            if (_stage == _Stage.waiting || _stage == _Stage.wrong)
                              Expanded(
                                child: BlockButton(
                                  key: const ValueKey('redo-show-answer'),
                                  label: 'Show the answer',
                                  kind: BlockButtonKind.outlined,
                                  onPressed: () => _showAnswer(card),
                                ),
                              ),
                            if (_stage == _Stage.wrong) ...[
                              const SizedBox(width: 8.0),
                              Expanded(
                                child: BlockButton(
                                  key: const ValueKey('redo-try-again'),
                                  label: 'Try again',
                                  onPressed: _tryAgain,
                                ),
                              ),
                            ],
                            if (_stage == _Stage.revealed || _stage == _Stage.solved)
                              Expanded(
                                child: BlockButton(
                                  key: const ValueKey('redo-next'),
                                  label: _index + 1 >= cards!.length
                                      ? 'Got it · done'
                                      : 'Got it · next',
                                  onPressed: _next,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      },
    );
  }
}
