import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:clock/clock.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_board_params.dart';
import 'package:lichess_mobile/src/model/game/move_time.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/repertoire.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/sound_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/puzzle/puzzle_thinking_clock.dart';
import 'package:lichess_mobile/src/view/training/repertoire_screen.dart' show positionAfterPath;
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/game_layout.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The moves (SAN) of [path] (UCI) from [from] (the start position by default), with their numbers:
/// "1. e4 c5 2. Nf3", "23… Qd4 24. Rxd4".
String pathSan(Iterable<String> path, {Position? from}) {
  Position position = from ?? Chess.initial;
  final buffer = StringBuffer();
  for (final uci in path) {
    final move = Move.parse(uci);
    if (move == null || !position.isLegal(move)) break;
    final (next, san) = position.makeSan(move);
    if (position.turn == Side.white) {
      buffer.write('${position.fullmoves}. ');
    } else if (buffer.isEmpty) {
      buffer.write('${position.fullmoves}… ');
    }
    buffer.write('$san ');
    position = next;
  }
  return buffer.toString().trim();
}

/// A training session: the cards due and the new ones, one after the other. The user plays the
/// move; after a wrong one they try again, or ask for the solution, and the card comes back at the
/// end of the session.
class const TrainingSessionScreen({
  /// The kind of cards trained, all when null.
  final TrainingKind? kind,

  /// The repertoire (its id) or game the cards come from, all when null.
  final String? sourceId,

  /// These cards only, due or not (a pattern's cases, the week's mistakes), instead of the queue.
  final IList<String>? cardIds,

  /// These moves of the user's games, as puzzles (a pattern's cases): those made already start at
  /// once, the others are made while the user solves (see [MistakePuzzleService.cardsForMoves]).
  final IList<({GameId gameId, int ply})>? moves,
  final String title = 'Training',

  /// What the review is, in the header: "Review · 3 of 12", "Missed tactic · 1 of 11", "Weekly
  /// review · 4 of 6".
  final String label = 'Review',

  /// Told each puzzle's first answer: whether it was right, and whether a wrong answer was the
  /// game's move again (the weekly review counts them).
  final ValueChanged<({String cardId, bool right, bool sameMove})>? onAnswered,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({
    TrainingKind? kind,
    String? sourceId,
    IList<String>? cardIds,
    IList<({GameId gameId, int ply})>? moves,
    String title = 'Training',
    String label = 'Review',
    ValueChanged<({String cardId, bool right, bool sameMove})>? onAnswered,
  }) => buildScreenRoute(
    screen: TrainingSessionScreen(
      kind: kind,
      sourceId: sourceId,
      cardIds: cardIds,
      moves: moves,
      title: title,
      label: label,
      onAnswered: onAnswered,
    ),
  );

  @override
  ConsumerState<TrainingSessionScreen> createState() => _TrainingSessionScreenState();
}

/// How the current card went.
enum _Answer() {
  waiting,

  /// Found the first time: the card counts as right.
  correct,

  /// A wrong move: the user tries again, or asks for the solution.
  wrong,

  /// The right move played after a wrong one: the card comes back at the end of the session.
  corrected,
}

/// [eval] (White's) from [side]'s point of view: "+1.2", "-0.4", "#3".
String _evalText(CardEval eval, Side side) {
  final sign = side == Side.white ? 1 : -1;
  if (eval.mate case final mate?) return mate * sign > 0 ? '#${mate.abs()}' : '#-${mate.abs()}';
  final pawns = (eval.cp ?? 0) * sign / 100;
  return '${pawns >= 0 ? '+' : ''}${pawns.toStringAsFixed(1)}';
}

/// How much [to] is better than [from] for [side], in pawns; null when a mate is involved.
double? _evalGain(CardEval from, CardEval to, Side side) {
  if (from.cp == null || to.cp == null) return null;
  return (to.cp! - from.cp!) * (side == Side.white ? 1 : -1) / 100;
}

/// The SAN of [uci] in [position], or the UCI if it isn't legal there.
String _san(Position position, String uci) {
  final move = Move.parse(uci);
  if (move == null || !position.isLegal(move)) return uci;
  return position.makeSan(move).$2;
}

/// When a card answered right comes back, after [schedule]: "Next in 6 days · right 2 times in a
/// row".
String _nextReviewText(ReviewSchedule schedule) {
  final days = schedule.intervalDays.round();
  final next = days <= 1 ? 'Next tomorrow' : 'Next in $days days';
  final inARow = schedule.reps == 1 ? 'right once' : 'right ${schedule.reps} times in a row';
  return '$next · $inARow';
}

/// "10 minutes ago", "just now".
String _ago(DateTime time) {
  final minutes = clock.now().difference(time).inMinutes;
  return minutes < 1 ? 'just now' : '$minutes ${minutes == 1 ? 'minute' : 'minutes'} ago';
}

/// Whether a card is learnt after [schedule] (see [isLearnt]).
bool _learntAfter(ReviewSchedule schedule) => schedule.reps >= 3 && schedule.intervalDays >= 21;

/// How long before the opponent's move is played: the one that sets a puzzle up, or a reply.
const _opponentDelay = Duration(milliseconds: 700);

/// How many cards of a kind were reviewed in the session, and how many of them were right the
/// first time.
typedef _KindCount = ({int done, int right});

class _TrainingSessionScreenState() extends ConsumerState<TrainingSessionScreen> {
  /// The cards left, the current one first; null while loading.
  List<TrainingCard>? _queue;

  /// The cards answered wrong in this session (reviewed again, without a second schedule change).
  final _failed = <String>{};

  /// The cards missed in this session and put back at the end, with when they were missed: they
  /// come back once, in yellow.
  final _retried = <String, DateTime>{};

  /// How each retry went: solved (on the retry), or missed again.
  final _retryResults = <String, bool>{};
  final _retriedCards = <TrainingCard>[];

  /// The puzzles of the session's [TrainingSessionScreen.moves] still being made.
  bool _preparing = false;

  /// What the engine says of a wrong move: its evaluation and the opponent's answer, played on the
  /// board; [_checking] while it looks.
  MoveOutcome? _outcome;
  Move? _reply;
  bool _checking = false;
  Timer? _replyTimer;

  /// The cards reviewed in this session (their first answer counted), right or wrong.
  final _done = <String>{};
  int _right = 0;

  /// The cards that became learnt with this session's right answer.
  int _learnt = 0;

  /// The cards due by the end of tomorrow, once the session is done: "Tomorrow: 9 due."
  int? _dueTomorrow;

  /// The cards reviewed and right the first time, by kind.
  final _byKind = <TrainingKind, _KindCount>{};

  /// Whether the user ended the session before clearing the queue.
  bool _endedEarly = false;

  /// The cards left out of a short session ("5 more"): still due.
  List<TrainingCard> _held = [];

  /// The new schedule of the current card, once answered right the first time.
  ReviewSchedule? _schedule;

  _Answer _answer = _Answer.waiting;

  /// The move the user played: the right one once found, or the wrong one.
  Move? _played;

  /// Whether the user asked for the solution after a wrong move: it shows as an arrow.
  bool _solutionShown = false;

  /// The move of the line shown while going through it (the number of moves from the start), null
  /// for the card's position.
  int? _viewPly;

  /// The moves of the card's solution played so far (UCI): the user's and the opponent's replies,
  /// for a puzzle of several moves.
  List<String> _progress = [];

  /// Whether the opponent's move that sets the card up has been played.
  bool _setupPlayed = false;

  /// Whether the user missed a move of the card this time: solving it then is right after a miss.
  bool _missed = false;

  /// How many cards were put on the board: the thinking clock starts from zero with each, even
  /// when a card comes back right after itself.
  int _shown = 0;

  /// The time spent in the session before [_since]: the total shown at the end.
  Duration _spent = Duration.zero;

  /// Since when the session's time counts; null when it doesn't (loading, over, in the
  /// background).
  DateTime? _since;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: _stopTime, onResume: _startTime);
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _replyTimer?.cancel();
    super.dispose();
  }

  /// Counts the session's time from now, while there are cards to review.
  void _startTime() {
    if (_queue != null && !_over && _since == null) _since = clock.now();
  }

  /// Stops counting the session's time: over, or in the background.
  void _stopTime() {
    if (_since case final since?) _spent += clock.now().difference(since);
    _since = null;
  }

  Future<void> _load() async {
    final userId = ref.read(authControllerProvider)?.user.id;
    if (userId == null) {
      setState(() => _queue = []);
      return;
    }
    final db = await ref.read(knightlyDatabaseProvider.future);
    if (widget.moves case final moves?) {
      // Those made already at once, the others as they're made: no waiting before the first.
      setState(() {
        _queue = [];
        _preparing = true;
      });
      _startTime();
      await ref
          .read(mistakePuzzleServiceProvider)
          .cardsForMoves(
            moves.toList(),
            onReady: (id) async {
              final cards = await readTrainingCards(db, userId, ids: IList([id]));
              if (!mounted || cards.isEmpty || _queue == null) return;
              final first = _queue!.isEmpty && !_endedEarly;
              setState(() => _queue!.add(cards.first));
              if (first) _playSetup();
            },
          );
      if (!mounted) return;
      setState(() => _preparing = false);
      if (_queue?.isEmpty ?? false) {
        _stopTime();
        _refreshSummaries();
      }
      return;
    }
    if (widget.cardIds case final ids?) {
      final cards = await readTrainingCards(db, userId, ids: ids);
      if (mounted) setState(() => _queue = cards.toList());
      _startTime();
      _playSetup();
      return;
    }
    final queue = await readTrainingQueue(
      db,
      userId,
      now: DateTime.now(),
      kind: widget.kind,
      sourceId: widget.sourceId,
    );
    if (mounted) setState(() => _queue = [...queue.due, ...queue.fresh]);
    _startTime();
    _playSetup();
  }

  TrainingCard? get _card => _queue?.firstOrNull;

  /// Plays the opponent's move that sets the current card up, after a moment to see the position
  /// before it.
  void _playSetup() {
    final card = _card;
    if (card == null || card.setup == null || _setupPlayed) return;
    unawaited(
      Future<void>.delayed(_opponentDelay, () {
        if (!mounted || _card?.id != card.id || _setupPlayed) return;
        unawaited(ref.read(soundServiceProvider).play(Sound.move));
        setState(() => _setupPlayed = true);
      }),
    );
  }

  /// The solution of [card]: the move to find, the opponent's reply, the next move to find...
  List<String> _solutionOf(TrainingCard card) => [card.answer, ...card.line];

  /// The position on the board: the card's, after the moves of its solution played so far.
  Position _positionNow(TrainingCard card) {
    Position position = Chess.fromSetup(Setup.parseFen(card.fen));
    for (final uci in _progress) {
      position = position.play(Move.parse(uci)!);
    }
    return position;
  }

  bool get _answered => _answer == _Answer.correct || _answer == _Answer.corrected;

  Future<void> _onMove(Move move) async {
    final card = _card;
    if (card == null) return;
    final solution = _solutionOf(card);
    final step = _progress.length;
    final position = _positionNow(card);
    final onLine = _sameMove(position, move, solution[step]);
    // Also right: a first move nearly as good, or a mate. The rest of the line doesn't follow them.
    final correct =
        onLine ||
        (step == 0 && card.alsoRight.contains(move.uci)) ||
        (position.isLegal(move) && position.play(move).isCheckmate);
    final sound = ref.read(soundServiceProvider);
    if (correct && onLine && step + 2 < solution.length) {
      // A move of the line, with more to find: the opponent replies.
      unawaited(sound.play(Sound.move));
      setState(() {
        _progress = [..._progress, solution[step]];
        _answer = _Answer.waiting;
        _played = null;
        _solutionShown = false;
      });
      await Future<void>.delayed(_opponentDelay);
      if (!mounted || _card?.id != card.id || _progress.length != step + 1) return;
      unawaited(sound.play(Sound.move));
      setState(() => _progress = [..._progress, solution[step + 1]]);
      return;
    }
    if (correct && _missed) {
      // Trying again after a miss: right, but not the first time.
      unawaited(sound.play(Sound.move));
      setState(() {
        _answer = _Answer.corrected;
        _played = move;
      });
      return;
    }
    if (correct) {
      unawaited(sound.play(Sound.confirmation));
      final first = _done.add(card.id);
      setState(() {
        _answer = _Answer.correct;
        _played = move;
        if (first) {
          _right++;
          _count(card.kind, right: true);
        }
      });
      if (first) widget.onAnswered?.call((cardId: card.id, right: true, sameMove: false));
      if (first) {
        final schedule = await ref.read(trainingReviewsProvider).record(card, correct: true);
        if (!mounted || _card?.id != card.id) return;
        setState(() {
          _schedule = schedule;
          if (_learntAfter(schedule) && !isLearnt(card)) _learnt++;
        });
      }
    } else {
      unawaited(sound.play(Sound.error));
      final first = _done.add(card.id);
      _failed.add(card.id);
      setState(() {
        _answer = _Answer.wrong;
        _played = move;
        _missed = true;
        _outcome = null;
        _reply = null;
        _checking = position.isLegal(move);
        if (first) _count(card.kind, right: false);
      });
      if (first) {
        widget.onAnswered?.call((
          cardId: card.id,
          right: false,
          sameMove: step == 0 && move.uci == card.played,
        ));
      }
      if (position.isLegal(move)) unawaited(_answerWrongMove(card, position, move));
      if (first) {
        await ref.read(trainingReviewsProvider).record(card, correct: false);
      }
    }
  }

  /// The wrong [move] stays on the board and the opponent answers it with the engine's best move,
  /// after a beat: why it's wrong, not only that it is.
  Future<void> _answerWrongMove(TrainingCard card, Position position, Move move) async {
    final started = clock.now();
    final shown = _shown;
    bool current() => mounted && _shown == shown && _answer == _Answer.wrong && _played == move;
    final outcome = await ref.read(mistakePuzzleServiceProvider).outcomeOf(position.fen, move);
    if (!current()) return;
    setState(() {
      _outcome = outcome;
      _checking = false;
    });
    final reply = outcome?.reply == null ? null : Move.parse(outcome!.reply!);
    if (reply == null) return;
    final after = position.play(move);
    if (!after.isLegal(reply)) return;
    final wait = _opponentDelay - clock.now().difference(started);
    _replyTimer?.cancel();
    _replyTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      if (!current()) return;
      final san = after.makeSan(reply).$2;
      unawaited(
        ref.read(soundServiceProvider).play(san.contains('x') ? Sound.capture : Sound.move),
      );
      setState(() => _reply = reply);
    });
  }

  /// Takes the wrong move (and the answer) back.
  void _tryAgain() {
    _replyTimer?.cancel();
    setState(() {
      _answer = _Answer.waiting;
      _played = null;
      _outcome = null;
      _reply = null;
      _checking = false;
    });
  }

  /// Counts a card of [kind] reviewed, [right] the first time or not.
  void _count(TrainingKind kind, {required bool right}) {
    final count = _byKind[kind] ?? (done: 0, right: 0);
    _byKind[kind] = (done: count.done + 1, right: count.right + (right ? 1 : 0));
  }

  /// The cards still due: those of the queue not reviewed in this session, and those left out of
  /// a short session.
  List<TrainingCard> get _stillDue => [
    ...?_queue?.where((card) => !_done.contains(card.id)),
    ..._held,
  ];

  /// Whether the session is over: the queue cleared, or ended early.
  bool get _over => _queue != null && (_endedEarly || (_card == null && !_preparing));

  Future<void> _countTomorrow() async {
    final userId = ref.read(authControllerProvider)?.user.id;
    if (userId == null) return;
    final db = await ref.read(knightlyDatabaseProvider.future);
    final now = DateTime.now();
    final tomorrow = await readTrainingQueue(
      db,
      userId,
      now: DateTime(now.year, now.month, now.day + 2),
    );
    if (mounted) setState(() => _dueTomorrow = tomorrow.due.length + tomorrow.fresh.length);
  }

  void _refreshSummaries() {
    ref.invalidate(trainingSummaryProvider);
    ref.invalidate(repertoiresProvider);
  }

  /// Asks whether to end the session (once a card was reviewed), and ends it.
  Future<void> _confirmEnd() async {
    if (_done.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final card = _card;
    final left = _stillDue.length;
    final end = await showAdaptiveBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final scheme = ColorScheme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'End the review?',
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 22, color: scheme.onSurface),
                ),
                // The prototype's ink rule under a sheet's title.
                Divider(height: 21, thickness: 1, color: scheme.onSurface),
                Text.rich(
                  TextSpan(
                    text: '${_done.length} done, $_right right first time.',
                    children: [
                      if (left > 0) ...[
                        const TextSpan(text: ' The '),
                        TextSpan(
                          text: '$left left',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const TextSpan(
                          text: ' stay due and come first next time; nothing is lost.',
                        ),
                      ],
                    ],
                  ),
                  style: const TextStyle(fontSize: 13.5),
                ),
                if (card != null && !_done.contains(card.id))
                  Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Text(
                      "The puzzle on the board now doesn't count: not as wrong, not as done.",
                      style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('training-end-keep'),
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('Keep going'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('training-end-confirm'),
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('End'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (end != true || !mounted) return;
    _stopTime();
    setState(() => _endedEarly = true);
    _refreshSummaries();
  }

  /// Goes on with up to 5 of the cards still due, after ending early.
  void _more() {
    final rest = _stillDue;
    setState(() {
      _queue = rest.take(5).toList();
      _held = rest.skip(5).toList();
      _endedEarly = false;
      _resetCard();
    });
    _startTime();
    _playSetup();
  }

  void _resetCard() {
    _shown++;
    _answer = _Answer.waiting;
    _played = null;
    _solutionShown = false;
    _viewPly = null;
    _schedule = null;
    _progress = [];
    _setupPlayed = false;
    _missed = false;
    _outcome = null;
    _reply = null;
    _checking = false;
    _replyTimer?.cancel();
  }

  /// Opens the card's position on the analysis board, with the solution, and a strip back to the
  /// review: "Puzzle 3 of 12 · from your review", yellow from a retry.
  void _analyse(TrainingCard card, {required String from, required bool retry}) {
    // From the position before the opponent's move that sets it up, if any, with the whole line.
    final setup = card.setup;
    final fen = setup?.fen ?? card.fen;
    final moves = pathSan([
      ?setup?.move,
      ..._solutionOf(card),
    ], from: Chess.fromSetup(Setup.parseFen(fen))).replaceAll('…', '...');
    Navigator.of(context).push(
      AnalysisScreen.buildRoute(
        AnalysisOptions.pgn(
          id: StringId('training-${card.id}'),
          orientation: card.orientation,
          pgn: '[SetUp "1"]\n[FEN "$fen"]\n\n$moves *',
          variant: .standard,
          isComputerAnalysisAllowed: true,
          initialMoveCursor: 1,
        ),
        fromReview: (label: from, retry: retry),
      ),
    );
  }

  /// Where [card] comes from, under its title: "Chess Tempo · 21 Dec", "From your game vs X, move
  /// 23", "My White · opening"; "· new" before its first review.
  String _sourceLine(TrainingCard card) {
    final from = switch (card.kind) {
      TrainingKind.opening => '${card.title} · opening',
      // "vs X, move 10": "From your game vs X · move 10 · mistake".
      TrainingKind.mistake => 'From your game ${card.title.replaceAll(', ', ' · ')} · mistake',
      TrainingKind.book || TrainingKind.imported => card.title,
    };
    return card.firstReviewedAt == null ? '$from · new' : from;
  }

  /// Whether [move] is [uci] in [position]: castling given as the king onto the rook, or two
  /// squares, is the same move.
  bool _sameMove(Position position, Move move, String uci) {
    if (move.uci == uci) return true;
    final expected = Move.parse(uci);
    if (expected is! NormalMove || move is! NormalMove || !position.isLegal(move)) return false;
    return position.normalizeMove(move) == position.normalizeMove(expected);
  }

  /// Whether [card] is back at the end of the review, after a miss.
  bool _isRetry(TrainingCard card) => _retried.containsKey(card.id);

  /// The next card. A card missed the first time goes back at the end of the review, once: missed
  /// again, it comes back another day instead of going round in a loop.
  void _next({bool skip = false}) {
    final queue = _queue;
    if (queue == null || queue.isEmpty) return;
    setState(() {
      final card = queue.removeAt(0);
      if (skip) {
        queue.add(card);
      } else if (_retried.containsKey(card.id)) {
        _retryResults[card.id] = !_missed;
      } else if (_missed) {
        _retried[card.id] = clock.now();
        _retriedCards.add(card);
        queue.add(card);
      }
      _resetCard();
    });
    if (queue.isEmpty && !_preparing) {
      _stopTime();
      _refreshSummaries();
      unawaited(_countTomorrow());
    }
    _playSetup();
  }

  /// Goes [delta] moves back or forward through the line that led to the card's position.
  void _step(TrainingCard card, int delta) {
    final current = _viewPly ?? card.path.length;
    final ply = (current + delta).clamp(0, card.path.length);
    if (ply == current) return;
    setState(() => _viewPly = ply == card.path.length ? null : ply);
    // The sound of the move that led to the position shown.
    if (ply > 0) {
      final before = positionAfterPath(card.path.take(ply - 1).toList());
      final san = _san(before, card.path[ply - 1]);
      unawaited(
        ref.read(soundServiceProvider).play(san.contains('x') ? Sound.capture : Sound.move),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = _queue;
    final card = _card;
    final scheme = ColorScheme.of(context);
    final over = _over;
    final stillDue = over ? _stillDue.length : 0;
    final early = over && stillDue > 0;
    // The card on the board, and how many there are: "Review · 2 of 14".
    final current = card == null || _done.contains(card.id) ? _done.length : _done.length + 1;
    // The puzzles planned (those still being made too); the retries come after them.
    final total = math.max(
      {..._done, ...?queue?.map((card) => card.id)}.length,
      widget.moves?.length ?? 0,
    );
    final onRetry = card != null && _isRetry(card);
    final retryNumber = _retryResults.length + 1;
    return PopScope(
      // Once a card was reviewed, leaving mid-session asks first.
      canPop: queue == null || over || _done.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmEnd());
      },
      child: PlatformScaffold(
        appBar: PlatformAppBar(
          // The progress segments are right below: no line between.
          borderless: true,
          // ✕ closes: during the session it asks first, as End does.
          leading: over && _done.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('training-close'),
                  icon: const Icon(Icons.close),
                  onPressed: over
                      ? () => Navigator.of(context).pop()
                      : () => unawaited(_confirmEnd()),
                ),
          centerTitle: true,
          // Small caps in the sans (not the app bar's serif): "REVIEW · 2 OF 14".
          titleTextStyle: TextStyle(
            fontFamily: TextTheme.of(context).bodyMedium?.fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: scheme.onSurfaceVariant,
          ),
          title: over
              ? const SizedBox.shrink()
              : Text(
                  (queue == null || card == null
                          ? widget.title
                          : onRetry
                          ? '${widget.label} · Retry $retryNumber of ${_retried.length}'
                          : '${widget.label} · $current of $total')
                      .toUpperCase(),
                  key: const ValueKey('training-progress'),
                ),
          actions: [
            if (!over)
              TextButton(
                key: const ValueKey('training-end'),
                onPressed: () => unawaited(_confirmEnd()),
                child: const Text(
                  'END',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.4),
                ),
              ),
          ],
        ),
        extendBodyBehindAppBar: false,
        body: queue == null
            ? const Center(child: CircularProgressIndicator.adaptive())
            : over && _done.isEmpty
            ? Center(
                child: Padding(
                  padding: Styles.bodyPadding,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Nothing to review right now', style: Styles.title),
                      const SizedBox(height: 8.0),
                      const Text(
                        'Come back later: cards come back when they are due.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16.0),
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ),
              )
            : over
            // The summary: what was done, by kind, and the XP.
            ? ListView(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                children: [
                  Text(
                    early ? '${_done.length} done.' : 'Done for today.',
                    key: const ValueKey('training-end-title'),
                    style: const TextStyle(fontFamily: Mono.serif, fontSize: 34),
                  ),
                  const SizedBox(height: 14),
                  // The numbers, between an ink rule and a hairline, a hairline between them.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: scheme.onSurface),
                        bottom: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, (value, label)) in [
                            (_done.length, _done.length == 1 ? 'puzzle' : 'puzzles'),
                            (_right, 'right first time'),
                            if (early)
                              (stillDue, 'still due')
                            else if (_retried.isNotEmpty)
                              (
                                '${_retryResults.values.where((solved) => solved).length}/'
                                    '${_retried.length}',
                                'retries',
                              )
                            else
                              (_learnt, 'newly learnt'),
                            (formatMoveTime(_spent), 'time spent'),
                          ].indexed)
                            Expanded(
                              child: Container(
                                padding: EdgeInsets.fromLTRB(i == 0 ? 0 : 12, 12, 8, 12),
                                decoration: i == 0
                                    ? null
                                    : BoxDecoration(
                                        border: Border(
                                          left: BorderSide(color: scheme.outlineVariant),
                                        ),
                                      ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$value',
                                      style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
                                    ),
                                    Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // The misses brought back at the end, and how each went.
                  if (_retriedCards.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: scheme.onSurface)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12.0, bottom: 4.0),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'RETRIED',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.6,
                                ),
                              ),
                            ),
                            Text(
                              'come back tomorrow',
                              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ),
                    for (final retried in _retriedCards)
                      Container(
                        key: ValueKey('training-retried-${retried.id}'),
                        padding: const EdgeInsets.symmetric(vertical: 10.0),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 3.0,
                              height: 30.0,
                              color: retryColor(context),
                              margin: const EdgeInsets.only(right: 12.0),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    retried.title,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    switch (_retryResults[retried.id]) {
                                      true => 'solved on the retry',
                                      false => 'missed again',
                                      null => 'not reached',
                                    },
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: _retryResults[retried.id] == true
                                          ? retryColor(context)
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 28),
                  // A section: an ink rule and a small-caps label.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: scheme.onSurface)),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.only(top: 12.0, bottom: 4.0),
                      child: Text(
                        'BY KIND',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.6,
                        ),
                      ),
                    ),
                  ),
                  for (final kind in TrainingKind.values)
                    if (_byKind[kind] case final count?)
                      Container(
                        key: ValueKey('training-kind-${kind.name}'),
                        padding: const EdgeInsets.symmetric(vertical: 10.0),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(switch (kind) {
                                    TrainingKind.opening => 'Opening lines',
                                    TrainingKind.mistake => 'From your games',
                                    TrainingKind.book => 'From your books',
                                    TrainingKind.imported => 'Imported',
                                  }, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  Text(
                                    '${count.right} of ${count.done} right',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${(count.right * 100 / count.done).round()} %',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 14),
                  Text(
                    [
                      if (early) 'The $stillDue left are in Due today, whenever you have a moment.',
                      if (!early && _dueTomorrow != null) 'Tomorrow: $_dueTomorrow due.',
                      '+${_right * kTrainingCardXp} XP',
                    ].join(' '),
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('training-done'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                  if (early) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const ValueKey('training-more'),
                      onPressed: _more,
                      child: Text('${math.min(5, stillDue)} more'),
                    ),
                  ],
                ],
              )
            : card == null
            // The next puzzle is still being made (a pattern's cases).
            ? Center(
                key: const ValueKey('training-preparing'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator.adaptive(),
                    const SizedBox(height: 12.0),
                    Text(
                      'Checking the best move…',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            : SafeArea(
                child: Builder(
                  builder: (context) {
                    final position = Chess.fromSetup(Setup.parseFen(card.fen));
                    // After the moves of the solution played so far.
                    final now = _positionNow(card);
                    final solution = _solutionOf(card);
                    final setup = card.setup;
                    final settingUp = setup != null && !_setupPlayed;
                    final lastMove = _progress.isNotEmpty
                        ? Move.parse(_progress.last)
                        : setup != null
                        ? Move.parse(setup.move)
                        : card.path.isNotEmpty
                        ? Move.parse(card.path.last)
                        : null;
                    final answer = _progress.length < solution.length
                        ? Move.parse(solution[_progress.length])
                        : null;
                    final viewPly = _viewPly;
                    final mySide = card.orientation;
                    final GameBoardParams board;
                    if (viewPly != null) {
                      // Going through the line: the position after its first moves.
                      board = GameBoardParams.readonly(
                        variant: .standard,
                        position: positionAfterPath(card.path.take(viewPly).toList()),
                        lastMove: viewPly > 0 ? Move.parse(card.path[viewPly - 1]) : null,
                      );
                    } else if (settingUp) {
                      // The position before the opponent's move, played in a moment.
                      board = GameBoardParams.readonly(
                        variant: .standard,
                        position: Chess.fromSetup(Setup.parseFen(setup.fen)),
                      );
                    } else if (_answered && _played != null) {
                      board = GameBoardParams.readonly(
                        variant: .standard,
                        position: now.play(_played!),
                        lastMove: _played,
                      );
                    } else if (_answer == _Answer.wrong &&
                        _played != null &&
                        now.isLegal(_played!)) {
                      // The wrong move stays on the board, and the opponent's answer once played.
                      final afterWrong = now.play(_played!);
                      board = GameBoardParams.readonly(
                        variant: .standard,
                        position: _reply != null ? afterWrong.play(_reply!) : afterWrong,
                        lastMove: _reply ?? _played,
                      );
                    } else {
                      board = GameBoardParams.interactive(
                        variant: .standard,
                        position: now,
                        playerSide: mySide == Side.white ? PlayerSide.white : PlayerSide.black,
                        lastMove: lastMove,
                        onMove: (move, {viaDragAndDrop}) => unawaited(_onMove(move)),
                      );
                    }
                    final canBack = (viewPly ?? card.path.length) > 0;
                    final canForward = viewPly != null;
                    final toPlay = now.turn == Side.white ? 'White to play' : 'Black to play';
                    final played = _played;
                    final retry = _isRetry(card);
                    final (String title, String subtitle) = switch (_answer) {
                      _ when viewPly != null => (
                        'Going through the game',
                        'Come back to the end to play.',
                      ),
                      // Back at the end after a miss: right on the retry, or missed again.
                      _Answer.correct when retry => (
                        'Solved on the retry',
                        'Comes back tomorrow, to make sure',
                      ),
                      _Answer.corrected when retry => ('Missed again', 'Comes back tomorrow'),
                      _Answer.correct || _Answer.corrected => (
                        _answer == _Answer.corrected ? 'Right, after a miss' : 'Solved',
                        _failed.contains(card.id)
                            ? 'Comes back at the end of this review'
                            : switch (_schedule) {
                                final schedule? when _learntAfter(schedule) =>
                                  'Learnt: it stops coming back',
                                final schedule? => _nextReviewText(schedule),
                                null => '',
                              },
                      ),
                      _Answer.wrong => (
                        played == null || !now.isLegal(played)
                            ? 'Not this one'
                            : '${_san(now, played.uci)}: not this one',
                        switch (_outcome) {
                          _ when _checking => 'Checking…',
                          (:final eval, :final reply) => [
                            if (reply != null && now.isLegal(played!))
                              'They answer ${_san(now.play(played), reply)}',
                            [
                              if (_progress.isEmpty && card.beforeEval != null)
                                'you had ${_evalText(card.beforeEval!, mySide)}',
                              'now ${_evalText(eval, mySide)}',
                            ].join(', '),
                          ].join(' · '),
                          null => 'Try another move.',
                        },
                      ),
                      _Answer.waiting when settingUp => (toPlay, "The opponent's move…"),
                      _Answer.waiting when _solutionShown => (toPlay, 'Play the move shown.'),
                      _Answer.waiting when _progress.isNotEmpty => (
                        'Right. Find the next move.',
                        _sourceLine(card),
                      ),
                      _Answer.waiting when retry => (
                        toPlay,
                        'Missed ${_ago(_retried[card.id]!)} · ${_sourceLine(card)}',
                      ),
                      _Answer.waiting => (toPlay, _sourceLine(card)),
                    };
                    final solutionText =
                        played != null &&
                            played.uci != card.answer &&
                            card.alsoRight.contains(played.uci)
                        ? 'Best: ${_san(position, card.answer)} · '
                              '${_san(position, played.uci)} is nearly as strong'
                        : pathSan(solution, from: position);
                    final layout = GameLayout(
                      key: ValueKey(card.id),
                      // The title is above the layout: the board right below it, the rest below
                      // the board. The screen insets it all, as the design.
                      topTableFlex: 0,
                      tableSidePadding: 0.0,
                      orientation: mySide,
                      boardParams: board,
                      // The solution, once asked for after a wrong move.
                      shapes:
                          _solutionShown && !_answered && viewPly == null && answer is NormalMove
                          ? ISet({Arrow(color: Mono.good, orig: answer.from, dest: answer.to)})
                          : null,
                      bottomTable: Padding(
                        padding: const EdgeInsets.only(top: 10.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 4.0,
                          children: [
                            // The whole line once solved, unless the mistake's evaluations show it.
                            if (_answered &&
                                viewPly == null &&
                                (card.kind != TrainingKind.mistake || card.bestEval == null))
                              Text(
                                solutionText,
                                key: const ValueKey('training-solution'),
                                textAlign: TextAlign.start,
                                style: const TextStyle(fontFamily: Mono.mono, fontSize: 14),
                              ),
                            // The moves that led to a position (not a game's: "You played…" says
                            // enough), while it's being solved.
                            if (!_answered &&
                                viewPly == null &&
                                card.path.isNotEmpty &&
                                card.kind != TrainingKind.mistake)
                              Text(
                                pathSan(card.path),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.start,
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                            if (_answer == _Answer.waiting &&
                                !settingUp &&
                                !_solutionShown &&
                                _progress.isEmpty &&
                                viewPly == null)
                              if (switch (card.kind) {
                                    TrainingKind.opening =>
                                      'Your move: what does your repertoire play?',
                                    // "You played…" below asks it.
                                    TrainingKind.mistake => null,
                                    TrainingKind.book ||
                                    TrainingKind.imported => 'Find the best move.',
                                  }
                                  case final prompt?)
                                Text(
                                  prompt,
                                  textAlign: TextAlign.start,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                            // A mistake: what the game's move lost, and what the right one gets.
                            if (card.kind == TrainingKind.mistake && viewPly == null)
                              _MistakeEvals(card: card, position: position, showBest: _answered),
                            // The user's note on the move, once answered: it may give it away.
                            if (card.kind == TrainingKind.mistake &&
                                viewPly == null &&
                                _answer != _Answer.waiting &&
                                card.played != null)
                              if (mistakeCardMove(card) case final move?)
                                if (ref
                                        .watch(
                                          moveNoteProvider((
                                            gameId: move.gameId,
                                            moves: [...card.path, card.played!].join(' '),
                                          )),
                                        )
                                        .value
                                    case final note?)
                                  Padding(
                                    key: const ValueKey('training-note'),
                                    padding: const EdgeInsets.only(top: 10.0),
                                    child: Text(
                                      'Your note: "$note"',
                                      textAlign: TextAlign.start,
                                      style: const TextStyle(fontFamily: Mono.serif, fontSize: 15),
                                    ),
                                  ),
                          ],
                        ),
                      ),
                      userActionsBar: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8.0),
                        child: Row(
                          children: [
                            // Through the moves that led to a game's position; held down, faster.
                            if (card.path.isNotEmpty) ...[
                              RepeatButton(
                                onLongPress: canBack ? () => _step(card, -1) : null,
                                child: SemanticIconButton(
                                  icon: const Icon(Icons.chevron_left),
                                  semanticsLabel: 'Previous move',
                                  onPressed: canBack ? () => _step(card, -1) : null,
                                ),
                              ),
                              RepeatButton(
                                onLongPress: canForward ? () => _step(card, 1) : null,
                                child: SemanticIconButton(
                                  icon: const Icon(Icons.chevron_right),
                                  semanticsLabel: 'Next move',
                                  onPressed: canForward ? () => _step(card, 1) : null,
                                ),
                              ),
                              const SizedBox(width: 4.0),
                            ],
                            if (_answered) ...[
                              Expanded(
                                child: OutlinedButton(
                                  key: const ValueKey('training-analyse'),
                                  onPressed: () => _analyse(
                                    card,
                                    from: retry
                                        ? 'Retry $retryNumber of ${_retried.length}'
                                        : 'Puzzle $current of $total',
                                    retry: retry,
                                  ),
                                  child: const Text('Analyse'),
                                ),
                              ),
                              const SizedBox(width: 8.0),
                              Expanded(
                                child: FilledButton(
                                  key: const ValueKey('training-next'),
                                  onPressed: _next,
                                  child: const Text('Next'),
                                ),
                              ),
                            ] else ...[
                              TextButton(
                                key: const ValueKey('training-skip'),
                                onPressed: () => _next(skip: true),
                                child: const Text('Skip'),
                              ),
                              const SizedBox(width: 4.0),
                              if (_answer == _Answer.wrong) ...[
                                Expanded(
                                  child: OutlinedButton(
                                    key: const ValueKey('training-show-solution'),
                                    // On one line beside Skip and the move buttons.
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 8.0),
                                    ),
                                    onPressed: _solutionShown
                                        ? null
                                        : () {
                                            _tryAgain();
                                            setState(() => _solutionShown = true);
                                          },
                                    // Smaller rather than cut off, on a narrow phone.
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Show solution', maxLines: 1, softWrap: false),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8.0),
                                Expanded(
                                  child: FilledButton(
                                    key: const ValueKey('training-try-again'),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 8.0),
                                    ),
                                    onPressed: _tryAgain,
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Try again', maxLines: 1, softWrap: false),
                                    ),
                                  ),
                                ),
                              ] else
                                const Spacer(),
                            ],
                          ],
                        ),
                      ),
                    );
                    return Column(
                      children: [
                        // The progress through the session, a segment a puzzle.
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 8.0),
                          // Done in blue, the current one in the ink, the rest grey; the misses
                          // back at the end in yellow.
                          child: Row(
                            key: const ValueKey('training-progress-bar'),
                            spacing: total + _retried.length > 20 ? 1.0 : 3.0,
                            children: [
                              for (var i = 0; i < total; i++)
                                Expanded(
                                  child: Container(
                                    height: 3.0,
                                    color: !onRetry && i == current - 1 && !_answered
                                        ? scheme.onSurface
                                        : i < current
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                  ),
                                ),
                              for (var i = 0; i < _retried.length; i++)
                                Expanded(
                                  child: Container(
                                    height: 3.0,
                                    color: onRetry && i == _retryResults.length && !_answered
                                        ? scheme.onSurface
                                        : i < _retryResults.length ||
                                              (onRetry && i == _retryResults.length)
                                        ? retryColor(context)
                                        : retryColor(context).withValues(alpha: 0.4),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 10.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                spacing: 8.0,
                                children: [
                                  // A miss back at the end.
                                  if (retry && !_answered)
                                    Container(
                                      key: const ValueKey('training-retry-mark'),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6.0,
                                        vertical: 1.0,
                                      ),
                                      decoration: ShapeDecoration(
                                        shape: StadiumBorder(
                                          side: BorderSide(color: retryColor(context)),
                                        ),
                                      ),
                                      child: Text(
                                        'RETRY',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.2,
                                          color: retryColor(context),
                                        ),
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      title,
                                      key: ValueKey(
                                        _answered ? 'training-solved' : 'training-title',
                                      ),
                                      style: TextStyle(
                                        fontFamily: Mono.serif,
                                        fontSize: 21,
                                        color: switch (_answer) {
                                          // Right, but not the first time.
                                          _Answer.correct when retry => retryColor(context),
                                          _Answer.corrected when retry => Mono.bad,
                                          _Answer.correct || _Answer.corrected => Mono.good,
                                          _Answer.wrong => Mono.bad,
                                          _Answer.waiting => scheme.onSurface,
                                        },
                                      ),
                                    ),
                                  ),
                                  // The time spent on the card, as in puzzles.
                                  PuzzleThinkingClock(
                                    puzzle: _shown,
                                    solving: !_answered,
                                    solved: _answer == _Answer.correct,
                                  ),
                                ],
                              ),
                              Text(
                                subtitle,
                                key: ValueKey(
                                  _answered ? 'training-next-review' : 'training-subtitle',
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0),
                            child: layout,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
    );
  }
}

/// A mistake's move played in the game; once answered, what it lost, the best move and what it
/// gets.
class const _MistakeEvals({
  required final TrainingCard card,

  /// The position of the mistake.
  required final Position position,
  required final bool showBest,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final before = card.beforeEval;
    final played = card.playedEval;
    final best = card.bestEval;
    final side = card.orientation;
    final scheme = ColorScheme.of(context);
    if (card.played == null) return const SizedBox.shrink();
    // Until answered, only the move played: the evaluations would give it away (a mate in one...).
    if (!showBest) {
      return Text(
        'You played ${_san(position, card.played!)} in the game',
        key: const ValueKey('training-you-played'),
        style: TextStyle(color: scheme.onSurfaceVariant),
      );
    }
    if (before == null || played == null) return const SizedBox.shrink();
    final loss = _evalGain(before, played, side);
    final gain = best != null ? _evalGain(played, best, side) : null;
    return Padding(
      padding: const EdgeInsets.only(top: 4.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'In your game: ${_san(position, card.played!)}  ',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                TextSpan(text: '${_evalText(before, side)} → '),
                TextSpan(
                  text: _evalText(played, side),
                  style: const TextStyle(color: Mono.bad, fontWeight: FontWeight.w800),
                ),
                if (loss != null)
                  TextSpan(
                    text: '  (${loss.toStringAsFixed(1)})',
                    style: const TextStyle(color: Mono.bad),
                  ),
              ],
            ),
            textAlign: TextAlign.start,
          ),
          if (best != null)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Best: ${_san(position, card.answer)}  ',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  TextSpan(
                    text: _evalText(best, side),
                    style: const TextStyle(color: Mono.good, fontWeight: FontWeight.w800),
                  ),
                  if (gain != null)
                    TextSpan(
                      text: '  (+${gain.toStringAsFixed(1)} on your move)',
                      style: const TextStyle(color: Mono.good),
                    ),
                ],
              ),
              textAlign: TextAlign.start,
            ),
        ],
      ),
    );
  }
}
