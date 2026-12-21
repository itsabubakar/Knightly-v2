import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/training/new_puzzle_screen.dart';
import 'package:lichess_mobile/src/view/training/training_session_screen.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:lichess_mobile/src/widgets/buttons.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:lichess_mobile/src/widgets/platform_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// When [card] comes back, at [now]: "new", "due today", "next tomorrow", "next in 6 days", or
/// "learnt".
String puzzleNextReview(TrainingCard card, DateTime now) {
  if (isLearnt(card)) return 'learnt';
  if (card.firstReviewedAt == null) return 'new';
  if (!card.dueAt.isAfter(now)) return 'due today';
  final days = DateTime(
    card.dueAt.year,
    card.dueAt.month,
    card.dueAt.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  return switch (days) {
    0 => 'due later today',
    1 => 'next tomorrow',
    _ => 'next in $days days',
  };
}

/// How [card] stands, for a list: "next in 6 days · right 2 in a row", "due today · missed 3
/// times", "learnt".
String puzzleRecordLine(TrainingCard card, DateTime now) {
  final next = puzzleNextReview(card, now);
  if (isLearnt(card)) return next;
  return [
    next,
    if (card.lapses > 0) 'missed ${card.lapses} ${card.lapses == 1 ? 'time' : 'times'}',
    if (card.reps > 0) 'right ${card.reps} in a row',
  ].join(' · ');
}

/// One of the user's puzzles: its position, where it comes from, its record and its solution
/// (hidden until asked for), to practise it, edit it (an imported one) or delete it.
class const PuzzleDetailScreen(final String cardId, {super.key}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute(String cardId) =>
      buildScreenRoute(screen: PuzzleDetailScreen(cardId));

  @override
  ConsumerState<PuzzleDetailScreen> createState() => _PuzzleDetailScreenState();
}

class _PuzzleDetailScreenState() extends ConsumerState<PuzzleDetailScreen> {
  bool _revealed = false;

  void _invalidate(TrainingCard card) {
    ref.invalidate(yourPuzzlesProvider);
    ref.invalidate(trainingSummaryProvider);
    ref.invalidate(bookPuzzleSourcesProvider);
    if (card.kind == TrainingKind.book) ref.invalidate(bookPuzzleIdsProvider(card.sourceId));
  }

  Future<void> _delete(TrainingCard card) async {
    final confirmed = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => PlatformAlertDialog(
        title: const Text('Delete this puzzle?'),
        content: const Text('It and its record are removed. This can’t be undone.'),
        actions: [
          PlatformDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          PlatformDialogAction(
            key: const ValueKey('puzzle-delete-confirm'),
            cupertinoIsDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final authUser = ref.read(authControllerProvider);
    if (authUser == null) return;
    final db = await ref.read(knightlyDatabaseProvider.future);
    await deleteTrainingCards(db, authUser.user.id, [card.id]);
    _invalidate(card);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cards = ref.watch(myPuzzleCardsProvider);
    final card = cards.value?.where((c) => c.id == widget.cardId).firstOrNull;
    final scheme = ColorScheme.of(context);
    final now = DateTime.now();
    final solution = card == null
        ? null
        : () {
            try {
              final san = pathSan([
                card.answer,
                ...card.line,
              ], from: Chess.fromSetup(Setup.parseFen(card.fen)));
              return san.isEmpty ? card.answer : san;
            } catch (_) {
              return card.answer;
            }
          }();

    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(card?.title ?? 'Puzzle'),
        actions: [
          if (card != null && card.kind == TrainingKind.imported)
            SemanticIconButton(
              key: const ValueKey('puzzle-detail-edit'),
              icon: const Icon(Icons.edit_outlined),
              semanticsLabel: 'Edit',
              onPressed: () async {
                await Navigator.of(context).push(
                  NewPuzzleScreen.buildRoute(
                    fen: card.fen,
                    source: PuzzleSource.values.asNameMap()[card.sourceId],
                    // Kept as it is unless another solution is picked.
                    setup: card.setup,
                    answer: Move.parse(card.answer),
                    line: card.line,
                  ),
                );
                _invalidate(card);
              },
            ),
          if (card != null)
            SemanticIconButton(
              key: const ValueKey('puzzle-detail-delete'),
              icon: const Icon(Icons.delete_outline),
              semanticsLabel: 'Delete',
              onPressed: () => unawaited(_delete(card)),
            ),
        ],
      ),
      body: switch (cards) {
        AsyncError() => const Center(child: Text('Could not load the puzzle.')),
        AsyncData() when card == null => Center(
          child: Text('This puzzle is gone.', style: TextStyle(color: scheme.onSurfaceVariant)),
        ),
        _ when card == null => const Center(child: CircularProgressIndicator.adaptive()),
        _ => ListView(
          children: [
            Padding(
              padding: Styles.bodyPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: BoardThumbnail(
                      size: MediaQuery.sizeOf(context).width - 32,
                      orientation: card.orientation,
                      fen: card.fen,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${card.orientation == Side.white ? 'White' : 'Black'} to play',
                    style: Styles.title,
                  ),
                  Text(puzzleSourceLabel(card), style: TextStyle(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _revealed
                  ? Text(
                      'Solution: $solution',
                      key: const ValueKey('puzzle-detail-solution'),
                      style: Styles.callout,
                    )
                  : OutlinedButton(
                      key: const ValueKey('puzzle-detail-reveal'),
                      onPressed: () => setState(() => _revealed = true),
                      child: const Text('Show the solution'),
                    ),
            ),
            ListSection(
              header: const Text('Record'),
              children: [
                ListTile(
                  title: const Text('Next review'),
                  trailing: Text(puzzleNextReview(card, now)),
                ),
                ListTile(title: const Text('Right in a row'), trailing: Text('${card.reps}')),
                ListTile(title: const Text('Missed'), trailing: Text('${card.lapses}')),
                ListTile(
                  title: const Text('Learnt'),
                  trailing: Text(isLearnt(card) ? 'Yes' : 'Not yet'),
                ),
              ],
            ),
            Padding(
              padding: Styles.bodyPadding,
              child: FilledButton(
                key: const ValueKey('puzzle-detail-practise'),
                onPressed: () async {
                  await Navigator.of(context).pushHidingTabBar(
                    TrainingSessionScreen.buildRoute(cardIds: IList([card.id]), title: card.title),
                  );
                  _invalidate(card);
                },
                child: const Text('Practise it'),
              ),
            ),
          ],
        ),
      },
    );
  }
}
