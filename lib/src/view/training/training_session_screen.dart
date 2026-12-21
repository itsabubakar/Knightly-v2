import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_board_params.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/repertoire.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/service/sound_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/training/repertoire_screen.dart' show positionAfterPath;
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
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
  final String title = 'Training',
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute({
    TrainingKind? kind,
    String? sourceId,
    IList<String>? cardIds,
    String title = 'Training',
  }) => buildScreenRoute(
    screen: TrainingSessionScreen(kind: kind, sourceId: sourceId, cardIds: cardIds, title: title),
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

  /// The cards reviewed in this session (their first answer counted), right or wrong.
  final _done = <String>{};
  int _right = 0;

  /// The cards that became learnt with this session's right answer.
  int _learnt = 0;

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

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final userId = ref.read(authControllerProvider)?.user.id;
    if (userId == null) {
      setState(() => _queue = []);
      return;
    }
    final db = await ref.read(knightlyDatabaseProvider.future);
    if (widget.cardIds case final ids?) {
      final cards = await readTrainingCards(db, userId, ids: ids);
      if (mounted) setState(() => _queue = cards.toList());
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
        if (first) _count(card.kind, right: false);
      });
      if (first) {
        await ref.read(trainingReviewsProvider).record(card, correct: false);
      }
    }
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
  bool get _over => _queue != null && (_endedEarly || _card == null);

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
                const SizedBox(height: 10),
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
    _playSetup();
  }

  void _resetCard() {
    _answer = _Answer.waiting;
    _played = null;
    _solutionShown = false;
    _viewPly = null;
    _schedule = null;
    _progress = [];
    _setupPlayed = false;
    _missed = false;
  }

  /// Opens the card's position on the analysis board, with the solution.
  void _analyse(TrainingCard card) {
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
      ),
    );
  }

  /// Whether [move] is [uci] in [position]: castling given as the king onto the rook, or two
  /// squares, is the same move.
  bool _sameMove(Position position, Move move, String uci) {
    if (move.uci == uci) return true;
    final expected = Move.parse(uci);
    if (expected is! NormalMove || move is! NormalMove || !position.isLegal(move)) return false;
    return position.normalizeMove(move) == position.normalizeMove(expected);
  }

  void _next({bool requeue = false}) {
    final queue = _queue;
    if (queue == null || queue.isEmpty) return;
    setState(() {
      final card = queue.removeAt(0);
      if (requeue) queue.add(card);
      _resetCard();
    });
    if (queue.isEmpty) _refreshSummaries();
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
    return PopScope(
      // Once a card was reviewed, leaving mid-session asks first.
      canPop: queue == null || over || _done.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmEnd());
      },
      child: PlatformScaffold(
        appBar: PlatformAppBar(
          leading: over && _done.isNotEmpty
              ? IconButton(
                  key: const ValueKey('training-close'),
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                )
              : null,
          title: over
              ? const SizedBox.shrink()
              : Text(
                  queue == null || card == null
                      ? widget.title
                      : '${widget.title} · ${queue.length} left',
                ),
          actions: [
            if (!over && _done.isNotEmpty)
              TextButton(
                key: const ValueKey('training-end'),
                onPressed: () => unawaited(_confirmEnd()),
                child: const Text('End'),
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
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      for (final (value, label) in [
                        (_done.length, _done.length == 1 ? 'puzzle' : 'puzzles'),
                        (_right, 'right first time'),
                        if (early) (stillDue, 'still due') else (_learnt, 'newly learnt'),
                      ])
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$value',
                                style: const TextStyle(fontFamily: Mono.serif, fontSize: 21),
                              ),
                              Text(
                                label,
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'By kind',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final kind in TrainingKind.values)
                    if (_byKind[kind] case final count?)
                      Padding(
                        key: ValueKey('training-kind-${kind.name}'),
                        padding: const EdgeInsets.symmetric(vertical: 8.0),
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
            ? const SizedBox.shrink()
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
                    return GameLayout(
                      key: ValueKey(card.id),
                      orientation: mySide,
                      boardParams: board,
                      // The solution, once asked for after a wrong move.
                      shapes:
                          _answer == _Answer.wrong &&
                              _solutionShown &&
                              viewPly == null &&
                              answer is NormalMove
                          ? ISet({Arrow(color: Mono.good, orig: answer.from, dest: answer.to)})
                          : null,
                      topTable: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              switch (card.kind) {
                                TrainingKind.opening => 'Opening',
                                TrainingKind.mistake => 'Your mistake',
                                TrainingKind.book => 'From your book',
                                TrainingKind.imported => 'Imported',
                              },
                              style: TextStyle(
                                color: scheme.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                              ),
                            ),
                            Text(card.title, style: Styles.sectionTitle),
                            if (card.path.isNotEmpty)
                              Text(
                                pathSan(card.path),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: scheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                      bottomTable: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_answered && viewPly == null) ...[
                              Text(
                                _answer == _Answer.corrected ? 'Right, after a miss' : 'Solved',
                                key: const ValueKey('training-solved'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontFamily: Mono.serif,
                                  fontSize: 22,
                                  color: Mono.good,
                                ),
                              ),
                              Text(
                                _failed.contains(card.id)
                                    ? 'Comes back later today'
                                    : switch (_schedule) {
                                        final schedule? when _learntAfter(schedule) =>
                                          'Learnt: it stops coming back',
                                        final schedule? => _nextReviewText(schedule),
                                        null => '',
                                      },
                                key: const ValueKey('training-next-review'),
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                              ),
                              // The solution, unless the mistake's evaluations show it.
                              if (card.kind != TrainingKind.mistake || card.bestEval == null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6.0),
                                  child: Text(
                                    _played != null &&
                                            _played!.uci != card.answer &&
                                            card.alsoRight.contains(_played!.uci)
                                        ? 'Best: ${_san(position, card.answer)} · '
                                              '${_san(position, _played!.uci)} is nearly as strong'
                                        : 'Solution: ${card.line.isEmpty ? _san(position, card.answer) : pathSan(solution, from: position)}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontFamily: Mono.mono, fontSize: 14),
                                  ),
                                ),
                            ] else
                              Text(
                                viewPly != null
                                    ? 'Going through the game: come back to the end to play.'
                                    : switch (_answer) {
                                        _Answer.waiting when settingUp => "The opponent's move…",
                                        _Answer.waiting when _progress.isNotEmpty =>
                                          'Right. Find the next move.',
                                        _Answer.waiting => switch (card.kind) {
                                          TrainingKind.opening =>
                                            'Your move: what does your repertoire play?',
                                          TrainingKind.mistake =>
                                            'Find the move you missed in your game.',
                                          TrainingKind.book ||
                                          TrainingKind.imported => 'Find the best move.',
                                        },
                                        _Answer.wrong when _solutionShown => 'Play the move shown.',
                                        _Answer.wrong => 'Not this one. Try again.',
                                        _Answer.correct || _Answer.corrected => '',
                                      },
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: viewPly != null
                                      ? scheme.onSurfaceVariant
                                      : _answer == _Answer.wrong
                                      ? Mono.bad
                                      : null,
                                ),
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
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontFamily: Mono.serif, fontSize: 15),
                                    ),
                                  ),
                          ],
                        ),
                      ),
                      userActionsBar: BottomBar(
                        cupertinoGlass: true,
                        children: [
                          if (_answered) ...[
                            BottomBarButton(
                              key: const ValueKey('training-analyse'),
                              label: 'Analyse',
                              showLabel: true,
                              icon: Icons.biotech_outlined,
                              onTap: () => _analyse(card),
                            ),
                            BottomBarButton(
                              key: const ValueKey('training-next'),
                              label: 'Next',
                              showLabel: true,
                              highlighted: true,
                              icon: Icons.arrow_forward,
                              onTap: () => _next(requeue: _answer == _Answer.corrected),
                            ),
                          ] else ...[
                            if (_answer == _Answer.wrong && !_solutionShown)
                              BottomBarButton(
                                key: const ValueKey('training-show-solution'),
                                label: 'Show solution',
                                showLabel: true,
                                icon: Icons.lightbulb_outline,
                                onTap: () => setState(() => _solutionShown = true),
                              ),
                            BottomBarButton(
                              label: 'Skip',
                              showLabel: true,
                              icon: Icons.skip_next,
                              onTap: () => _next(requeue: true),
                            ),
                          ],
                          // Held down, they go through the moves.
                          RepeatButton(
                            onLongPress: canBack ? () => _step(card, -1) : null,
                            child: BottomBarButton(
                              label: 'Previous move',
                              icon: Icons.chevron_left,
                              showTooltip: false,
                              onTap: canBack ? () => _step(card, -1) : null,
                            ),
                          ),
                          RepeatButton(
                            onLongPress: canForward ? () => _step(card, 1) : null,
                            child: BottomBarButton(
                              label: 'Next move',
                              icon: Icons.chevron_right,
                              showTooltip: false,
                              onTap: canForward ? () => _step(card, 1) : null,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}

/// The evaluations of a mistake: the move played in the game and what it lost, then (once found)
/// the best move and what it gets.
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
    if (before == null || played == null || card.played == null) return const SizedBox.shrink();
    final loss = _evalGain(before, played, side);
    final gain = best != null ? _evalGain(played, best, side) : null;
    return Padding(
      padding: const EdgeInsets.only(top: 8.0),
      child: Column(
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
            textAlign: TextAlign.center,
          ),
          if (showBest && best != null)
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
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }
}
