import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/review/tag_move_sheet.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/bottom_bar.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:material_ui/material_ui.dart';

/// What a [TagQueue] goes through.
enum TagQueueKind() {
  /// The moves the analysis flagged that the user hasn't tagged: tagging one goes to the next.
  toTag,

  /// A pattern's cases: looking at each, one after the other.
  cases,
}

/// A move of a [TagQueue]: the move at [ply] of the user's game [gameId].
@immutable
class const TagQueueItem({
  required final GameId gameId,
  required final int ply,
  required final String san,
  required final Side orientation,
  required final String opponent,

  /// The mistake card of the move (moves to tag), taken off the list by "Not a mistake".
  final String? cardId,
}) {
  /// "18. h3" or "22…g5".
  String get moveLabel => '${(ply + 1) ~/ 2}${ply.isOdd ? '. ' : '…'}$san';
}

/// The moves to tag, or a pattern's cases, gone through on the analysis board of each game, at the
/// move: a strip on top says where the user is and takes them to the next move, then the next game.
@immutable
class const TagQueue({
  required final TagQueueKind kind,

  /// "To tag", or the pattern's name.
  required final String label,
  required final IList<TagQueueItem> items,
  final int index = 0,
}) {
  TagQueueItem get item => items[index];

  bool get isLast => index >= items.length - 1;

  TagQueue at(int i) => TagQueue(kind: kind, label: label, items: items, index: i);

  /// The index of the first move of the next game, or null if this game is the last.
  int? get nextGameIndex {
    for (var i = index + 1; i < items.length; i++) {
      if (items[i].gameId != item.gameId) return i;
    }
    return null;
  }

  /// The moves of the queue in [gameId].
  int movesIn(GameId gameId) => items.where((it) => it.gameId == gameId).length;

  /// The number of games from [from] on.
  int gamesFrom(int from) => {for (final it in items.skip(from)) it.gameId}.length;

  /// The analysis board of the game of the current move, opened at the move.
  AnalysisOptions get options => AnalysisOptions.archivedGame(
    orientation: item.orientation,
    gameId: item.gameId,
    initialMoveCursor: item.ply,
  );

  Route<dynamic> get route => AnalysisScreen.buildRoute(options, queue: this);
}

/// Opens the analysis board on the first move of [queue].
Future<void> openTagQueue(BuildContext context, TagQueue queue) async {
  if (queue.items.isEmpty) return;
  await Navigator.of(context).pushHidingTabBar(queue.route);
}

/// Opens the moves to tag (of the game [gameId], or of the games [gameIds], when given) on the
/// analysis board, one after the other.
Future<void> openMovesToTag(
  BuildContext context,
  WidgetRef ref, {
  String? gameId,
  ISet<String>? gameIds,
}) async {
  final snackBar = SnackBarPresenter.of(context);
  final cards = await ref.read(movesToTagProvider.future);
  final items = [
    for (final card in cards)
      if (mistakeCardMove(card) case final move?
          when (gameId == null || move.gameId == gameId) &&
              (gameIds == null || gameIds.contains(move.gameId)))
        TagQueueItem(
          gameId: GameId(move.gameId),
          ply: move.ply,
          san: _playedSan(card),
          orientation: card.orientation,
          opponent: _opponent(card.title),
          cardId: card.id,
        ),
  ];
  // The moves of a game together, in the order of the game.
  final order = <GameId>[];
  for (final item in items) {
    if (!order.contains(item.gameId)) order.add(item.gameId);
  }
  items.sort((a, b) {
    final byGame = order.indexOf(a.gameId).compareTo(order.indexOf(b.gameId));
    return byGame != 0 ? byGame : a.ply.compareTo(b.ply);
  });
  if (items.isEmpty) {
    if (snackBar.mounted) {
      snackBar.show('Nothing to tag: every move the analysis flagged has a tag.');
    }
    return;
  }
  if (!context.mounted) return;
  await openTagQueue(
    context,
    TagQueue(kind: TagQueueKind.toTag, label: 'To tag', items: items.toIList()),
  );
}

/// The move a mistake card's user played, in SAN.
String _playedSan(TrainingCard card) {
  final played = card.played != null ? Move.parse(card.played!) : null;
  final position = Chess.fromSetup(Setup.parseFen(card.fen));
  return played != null && position.isLegal(played)
      ? position.makeSan(played).$2
      : card.played ?? '';
}

/// "vs MarcoP, move 23" → "MarcoP".
String _opponent(String title) {
  final start = title.startsWith('vs ') ? 3 : 0;
  final comma = title.lastIndexOf(',');
  return title.substring(start, comma > start ? comma : title.length);
}

/// The path of the move at [ply] on the mainline of [root].
UciPath mainlinePathAt(ViewNode root, int ply) =>
    UciPath.fromIds(root.mainline.take(ply - root.position.ply).map((branch) => branch.id));

/// Gives the analysis board's bottom bar the queue's Tag action.
class const TagQueueScope({
  /// Tags the queue's move, wherever the board is.
  required final VoidCallback onTag,
  required super.child,
  super.key,
}) extends InheritedWidget {
  static TagQueueScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TagQueueScope>();

  @override
  bool updateShouldNotify(TagQueueScope oldWidget) => onTag != oldWidget.onTag;
}

/// The analysis board's body going through a [TagQueue]: the strip on top (or the panel at the end
/// of a game), and the queue's Tag action for the bottom bar.
class const TagQueueHost({
  required final TagQueue queue,
  required final AnalysisOptions options,
  required final Widget child,
  super.key,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<TagQueueHost> createState() => _TagQueueHostState();
}

class _TagQueueHostState() extends ConsumerState<TagQueueHost> {
  late TagQueue _queue = widget.queue;

  /// The game's moves are done: the panel offers the next game.
  bool _gameDone = false;

  /// The user stays on the game after its moves: a small "Next game" link instead of the panel.
  bool _stay = false;

  /// The moves tagged in this game, for the panel.
  int _tagged = 0;

  AnalysisController get _controller =>
      ref.read(analysisControllerProvider(widget.options).notifier);

  /// Goes to the queue's move [i]: on this board if it's in this game, else the game's board.
  void _goTo(int i) {
    final next = _queue.at(i);
    if (next.item.gameId != _queue.item.gameId) {
      Navigator.of(context).pushReplacement(next.route);
      return;
    }
    setState(() {
      _queue = next;
      _gameDone = false;
      _stay = false;
    });
    _backToMove();
  }

  void _backToMove() {
    final root = ref.read(analysisControllerProvider(widget.options)).value?.root;
    if (root == null) return;
    _controller.userJump(mainlinePathAt(root, _queue.item.ply));
  }

  /// The next move: of this game, or the end of the game (moves to tag) or the next game's (cases).
  void _next() {
    if (_queue.isLast) {
      setState(() => _gameDone = true);
      return;
    }
    final i = _queue.index + 1;
    if (_queue.kind == TagQueueKind.toTag && _queue.items[i].gameId != _queue.item.gameId) {
      setState(() => _gameDone = true);
      return;
    }
    _goTo(i);
  }

  /// The cases as puzzles: the one review flow, find the move. It opens at once: the puzzles not
  /// made yet are made while the user solves.
  void _redo() => Navigator.of(context).pushReplacement(
    TrainingSessionScreen.buildRoute(
      title: _queue.label,
      label: _queue.label,
      moves: [for (final item in _queue.items) (gameId: item.gameId, ply: item.ply - 1)].toIList(),
    ),
  );

  Future<void> _tag() async {
    final state = ref.read(analysisControllerProvider(widget.options)).value;
    final authUser = ref.read(authControllerProvider);
    final game = state?.archivedGame;
    final mySide = authUser != null ? game?.playerSideOf(authUser.user.id) : null;
    if (state == null || game == null || mySide == null) return;
    final item = _queue.item;
    final path = mainlinePathAt(state.root, item.ply);
    final toTag = _queue.kind == TagQueueKind.toTag;
    final exit = await showReviewSheet(
      context,
      ref,
      info: reviewedGameInfo(context, game, mySide),
      ply: item.ply,
      san: item.san,
      options: widget.options,
      path: path,
      verdict: analysisVerdict(state.root.branchesOn(path).lastOrNull?.nags),
      doneLabel: toTag ? 'Save · next' : 'Done',
      notAMistake: toTag && item.cardId != null,
    );
    if (!mounted || !toTag) return;
    switch (exit) {
      case ReviewSheetExit.done:
        final review = ref.read(gameReviewProvider(item.gameId)).value;
        if (review?.tagsAt(item.ply).isNotEmpty ?? false) {
          _tagged++;
          _next();
        }
      case ReviewSheetExit.notAMistake:
        final userId = ref.read(authControllerProvider)?.user.id;
        if (userId == null) return;
        final db = await ref.read(knightlyDatabaseProvider.future);
        // Not a mistake: not a puzzle either.
        await deleteTrainingCards(db, userId, [item.cardId!]);
        ref.invalidate(movesToTagProvider);
        if (mounted) _next();
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final queue = _queue;
    final item = queue.item;
    final root = ref.watch(analysisControllerProvider(widget.options).select((s) => s.value?.root));
    final currentPath = ref.watch(
      analysisControllerProvider(widget.options).select((s) => s.value?.currentPath),
    );
    final currentNode = ref.watch(
      analysisControllerProvider(widget.options).select((s) => s.value?.currentNode),
    );
    final atMove = root == null || currentPath == mainlinePathAt(root, item.ply);
    final position = '${queue.label} · ${queue.index + 1} of ${queue.items.length}';
    final nextGame = queue.nextGameIndex;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);

    // A game's moves done: a card floats over the moves, above the bottom bar, instead of the strip.
    Widget? top;
    Widget? panel;
    if (_gameDone && !_stay) {
      panel = Container(
        key: const ValueKey('tag-queue-panel'),
        padding: const EdgeInsets.fromLTRB(16.0, 14.0, 16.0, 6.0),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8.0),
          border: Border.all(color: scheme.outlineVariant),
          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 16.0)],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: switch ((queue.kind, nextGame)) {
            // The last case.
            (TagQueueKind.cases, _) => [
              Text(
                '${queue.items.length} cases, in ${queue.gamesFrom(0)} games · seen',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text('Now try to find the right move in each.', style: muted),
              const SizedBox(height: 10.0),
              FilledButton(
                key: const ValueKey('tag-queue-redo'),
                onPressed: _redo,
                child: const Text('Redo them as puzzles'),
              ),
              TextButton(
                key: const ValueKey('tag-queue-back'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back to the pattern'),
              ),
            ],
            (TagQueueKind.toTag, final next?) => [
              Text(
                'vs ${item.opponent}, done · $_tagged tagged',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '${queue.items.length - next} left in ${queue.gamesFrom(next)} '
                '${queue.gamesFrom(next) == 1 ? 'game' : 'games'}',
                style: muted,
              ),
              const SizedBox(height: 10.0),
              FilledButton(
                key: const ValueKey('tag-queue-next-game'),
                onPressed: () => _goTo(next),
                child: Text(
                  'Next game · vs ${queue.items[next].opponent}, '
                  '${queue.movesIn(queue.items[next].gameId)} to tag',
                ),
              ),
              TextButton(
                key: const ValueKey('tag-queue-stay'),
                onPressed: () => setState(() => _stay = true),
                child: const Text('Stay on this game'),
              ),
            ],
            (TagQueueKind.toTag, null) => [
              Text(
                'vs ${item.opponent}, done · $_tagged tagged',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text('Nothing left to tag.', style: muted),
              const SizedBox(height: 10.0),
              FilledButton(
                key: const ValueKey('tag-queue-back'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
              TextButton(
                key: const ValueKey('tag-queue-stay'),
                onPressed: () => setState(() => _stay = true),
                child: const Text('Stay on this game'),
              ),
            ],
          },
        ),
      );
    } else {
      final String text;
      final String? action;
      final VoidCallback? onAction;
      if (_gameDone) {
        // Staying on the game after its moves.
        text = '${queue.label} · vs ${item.opponent}, done';
        action = nextGame != null ? 'Next game ›' : null;
        onAction = nextGame != null ? () => _goTo(nextGame) : null;
      } else if (!atMove) {
        final here = currentNode?.sanMove?.san;
        final ply = currentNode?.position.ply;
        text = here != null && ply != null
            ? "$position · you're at ${(ply + 1) ~/ 2}${ply.isOdd ? '. ' : '…'}$here"
            : position;
        action = 'Back to ${item.moveLabel}';
        onAction = _backToMove;
      } else {
        text = '$position · vs ${item.opponent} · ${item.moveLabel}';
        action = queue.kind == TagQueueKind.toTag ? 'Skip' : 'Next';
        onAction = _next;
      }
      top = Container(
        key: const ValueKey('tag-queue-strip'),
        padding: const EdgeInsets.fromLTRB(16.0, 6.0, 4.0, 6.0),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          border: Border(bottom: BorderSide(color: scheme.outlineVariant, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.0, fontWeight: FontWeight.w600),
              ),
            ),
            if (action != null)
              TextButton(
                key: const ValueKey('tag-queue-action'),
                onPressed: onAction,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(action),
              ),
          ],
        ),
      );
    }

    return TagQueueScope(
      onTag: _tag,
      child: Column(
        children: [
          ?top,
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: widget.child),
                if (panel != null)
                  Positioned(
                    left: 16.0,
                    right: 16.0,
                    bottom: BottomBar.heightOf(context) + 12.0,
                    child: panel,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
