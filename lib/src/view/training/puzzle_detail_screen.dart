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
import 'package:lichess_mobile/src/widgets/adaptive_bottom_sheet.dart';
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

/// Reloads what shows [card]'s puzzles: the lists and counts, and its book's puzzles.
void invalidatePuzzles(WidgetRef ref, TrainingCard card) {
  ref.invalidate(yourPuzzlesProvider);
  ref.invalidate(trainingSummaryProvider);
  ref.invalidate(bookPuzzleSourcesProvider);
  if (card.kind == TrainingKind.book) ref.invalidate(bookPuzzleIdsProvider(card.sourceId));
}

/// Opens [card] on the board, to solve it now, outside the schedule.
Future<void> practisePuzzle(BuildContext context, WidgetRef ref, TrainingCard card) async {
  await Navigator.of(context).pushHidingTabBar(
    TrainingSessionScreen.buildRoute(cardIds: IList([card.id]), title: card.title),
  );
  invalidatePuzzles(ref, card);
}

/// Edits the imported puzzle [card]: its solution and source, the rest kept unless changed.
Future<void> editPuzzle(BuildContext context, WidgetRef ref, TrainingCard card) async {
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
  invalidatePuzzles(ref, card);
}

/// Asks whether to delete [card], and deletes it; whether it was deleted.
Future<bool> deletePuzzle(BuildContext context, WidgetRef ref, TrainingCard card) async {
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
  if (confirmed != true || !context.mounted) return false;
  final authUser = ref.read(authControllerProvider);
  if (authUser == null) return false;
  final db = await ref.read(knightlyDatabaseProvider.future);
  await deleteTrainingCards(db, authUser.user.id, [card.id]);
  invalidatePuzzles(ref, card);
  return true;
}

/// What to do with [card], held down in a list: practise it, open it, edit it (an imported one) or
/// delete it.
Future<void> showPuzzleActions(BuildContext context, WidgetRef ref, TrainingCard card) {
  final navigator = Navigator.of(context);
  final now = DateTime.now();
  return showAdaptiveBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final scheme = ColorScheme.of(sheetContext);
      void then(Future<void> Function() action) {
        Navigator.of(sheetContext).pop();
        unawaited(action());
      }

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: BoardThumbnail(size: 56, orientation: card.orientation, fen: card.fen),
              title: Text(
                card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Styles.bold,
              ),
              subtitle: Text(puzzleRecordLine(card, now)),
            ),
            const Divider(height: 1),
            ListTile(
              key: const ValueKey('puzzle-actions-practise'),
              leading: const Icon(Icons.play_arrow_outlined),
              title: const Text('Practise it'),
              onTap: () => then(() => practisePuzzle(navigator.context, ref, card)),
            ),
            ListTile(
              key: const ValueKey('puzzle-actions-open'),
              leading: const Icon(Icons.visibility_outlined),
              title: const Text('Open'),
              subtitle: const Text('Its record, and the solution if you ask'),
              onTap: () => then(() => navigator.push(PuzzleDetailScreen.buildRoute(card.id))),
            ),
            if (card.kind == TrainingKind.imported)
              ListTile(
                key: const ValueKey('puzzle-actions-edit'),
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit'),
                subtitle: const Text('Its solution and where it comes from'),
                onTap: () => then(() => editPuzzle(navigator.context, ref, card)),
              ),
            ListTile(
              key: const ValueKey('puzzle-actions-delete'),
              leading: Icon(Icons.delete_outline, color: scheme.error),
              title: Text('Delete', style: TextStyle(color: scheme.error)),
              onTap: () => then(() => deletePuzzle(navigator.context, ref, card)),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// One of the user's puzzles in a list: its board, title and record. Tapped, it opens; held down,
/// its actions (practise, open, edit, delete).
class const PuzzleCardTile(final TrainingCard card, {required final DateTime now, super.key})
    extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      leading: BoardThumbnail(size: 48, orientation: card.orientation, fen: card.fen),
      title: Text(card.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(puzzleRecordLine(card, now)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(PuzzleDetailScreen.buildRoute(card.id)),
      onLongPress: () => unawaited(showPuzzleActions(context, ref, card)),
    );
  }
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

  Future<void> _delete(TrainingCard card) async {
    if (await deletePuzzle(context, ref, card) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cards = ref.watch(allPuzzleCardsProvider);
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
              onPressed: () => unawaited(editPuzzle(context, ref, card)),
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
                onPressed: () => unawaited(practisePuzzle(context, ref, card)),
                child: const Text('Practise it'),
              ),
            ),
          ],
        ),
      },
    );
  }
}
