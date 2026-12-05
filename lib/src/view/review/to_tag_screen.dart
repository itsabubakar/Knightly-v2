import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/db/knightly_database.dart';
import 'package:lichess_mobile/src/model/auth/auth_controller.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/local_analysis/move_comments.dart';
import 'package:lichess_mobile/src/model/review/game_review.dart';
import 'package:lichess_mobile/src/model/review/game_tags.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The moves the analysis flagged in the user's games that they haven't tagged, one at a time: the
/// position before the move and what they played, but not the best move. Naming what went wrong
/// (a tag, a note) is the work of recognising.
class const ToTagScreen({
  /// One game's moves only, when given.
  final String? gameId,

  /// These games' moves only, when given (the weekly review's week).
  final ISet<String>? gameIds,
  super.key,
}) extends ConsumerStatefulWidget {
  static Route<dynamic> buildRoute({String? gameId, ISet<String>? gameIds}) => buildScreenRoute(
    screen: ToTagScreen(gameId: gameId, gameIds: gameIds),
  );

  @override
  ConsumerState<ToTagScreen> createState() => _ToTagScreenState();
}

/// [eval] (White's) from [side]'s point of view, in pawns: "+1.2", "−0.4", "#3".
String _evalText(CardEval eval, Side side) {
  final sign = side == Side.white ? 1 : -1;
  if (eval.mate case final mate?) return mate * sign > 0 ? '#${mate.abs()}' : '#-${mate.abs()}';
  final pawns = (eval.cp ?? 0) * sign / 100;
  return '${pawns >= 0 ? '+' : '−'}${pawns.abs().toStringAsFixed(1)}';
}

class _ToTagScreenState() extends ConsumerState<ToTagScreen> {
  /// The cards done in this visit (tagged or dismissed): they leave the queue at once.
  final _done = <String>{};
  final _selected = <String>{};
  final _note = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _next(TrainingCard card) {
    setState(() {
      _done.add(card.id);
      _selected.clear();
      _note.clear();
      _saving = false;
    });
  }

  /// "vs MarcoP, move 23" → "MarcoP".
  static String _opponent(TrainingCard card) {
    final title = card.title;
    final start = title.startsWith('vs ') ? 3 : 0;
    final comma = title.lastIndexOf(',');
    return title.substring(start, comma > start ? comma : title.length);
  }

  Future<void> _tag(TrainingCard card, ({String gameId, int ply}) move, String san) async {
    setState(() => _saving = true);
    final gameId = GameId(move.gameId);
    final authUser = ref.read(authControllerProvider);
    final db = await ref.read(knightlyDatabaseProvider.future);
    // The game's date, from the synced games.
    final rows = authUser == null
        ? const <Map<String, Object?>>[]
        : await db.query(
            'game_record',
            columns: ['finishedAt'],
            where: 'id = ? AND userId = ?',
            whereArgs: [move.gameId, authUser.user.id.value],
          );
    final ReviewedGameInfo info = (
      gameId: gameId,
      opponent: _opponent(card),
      playedAt: rows.isEmpty
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(rows.first['finishedAt']! as int),
      orientation: card.orientation,
      plies: null,
    );
    // Kept alive while it saves.
    final keep = ref.listenManual(gameReviewProvider(gameId), (_, _) {});
    try {
      final review = ref.read(gameReviewProvider(gameId).notifier);
      for (final tagId in _selected) {
        await review.toggleTag(ply: move.ply, san: san, tagId: tagId, info: info);
      }
      if (_note.text.trim().isNotEmpty && card.played != null) {
        await saveMoveComment(db, gameId, [...card.path, card.played!].join(' '), _note.text);
      }
    } finally {
      keep.close();
    }
    if (mounted) _next(card);
  }

  Future<void> _dismiss(TrainingCard card) async {
    final userId = ref.read(authControllerProvider)?.user.id;
    if (userId == null) return;
    final db = await ref.read(knightlyDatabaseProvider.future);
    // Not a mistake: not a puzzle either.
    await deleteTrainingCards(db, userId, [card.id]);
    if (mounted) _next(card);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final queue = ref.watch(movesToTagProvider);
    final ofGame = queue.value?.where(
      (card) => switch (mistakeCardMove(card)?.gameId) {
        final id =>
          (widget.gameId == null || id == widget.gameId) &&
              (widget.gameIds == null || widget.gameIds!.contains(id)),
      },
    );
    final cards = ofGame?.where((card) => !_done.contains(card.id)).toList();
    final total = ofGame?.length ?? 0;
    final card = cards?.firstOrNull;
    final move = card != null ? mistakeCardMove(card) : null;
    final tags = ref.watch(tagListProvider).where((tag) => tag.kind == TagKind.mistake);

    final position = card != null ? Chess.fromSetup(Setup.parseFen(card.fen)) : null;
    final played = card?.played != null ? Move.parse(card!.played!) : null;
    final san = position != null && played != null && position.isLegal(played)
        ? position.makeSan(played).$2
        : card?.played ?? '';

    return PlatformScaffold(
      appBar: PlatformAppBar(
        title: Text(card == null ? 'To tag' : 'To tag · ${total - cards!.length + 1} of $total'),
      ),
      body: switch (queue) {
        AsyncData() when card == null || move == null || position == null => Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Text(
              'Nothing to tag: every move the analysis flagged has a tag.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        ),
        AsyncData() => _CardView(
          card: card!,
          move: move!,
          san: san,
          tags: tags.toList(),
          selected: _selected,
          note: _note,
          saving: _saving,
          onToggle: (id, on) => setState(() => on ? _selected.add(id) : _selected.remove(id)),
          onDismiss: () => _dismiss(card),
          onTag: () => _tag(card, move, san),
        ),
        AsyncError() => const Center(child: Text('Could not load the moves to tag.')),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }
}

/// A flagged move: the position before it, what the user played, the tags and a note.
class const _CardView({
  required final TrainingCard card,
  required final ({String gameId, int ply}) move,
  required final String san,
  required final List<GameTag> tags,
  required final Set<String> selected,
  required final TextEditingController note,
  required final bool saving,
  required final void Function(String id, bool on) onToggle,
  required final VoidCallback onDismiss,
  required final VoidCallback onTag,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boardPrefs = ref.watch(boardPreferencesProvider);
    final evals = switch ((card.beforeEval, card.playedEval)) {
      (final before?, final after?) =>
        '${_evalText(before, card.orientation)} → ${_evalText(after, card.orientation)}',
      _ => null,
    };
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 8.0),
            child: Text(card.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          StaticChessboard(
            size: constraints.maxWidth,
            orientation: card.orientation,
            fen: card.fen,
            settings: StaticChessboardSettings.fromBoardSettings(
              boardPrefs.toBoardSettings(
                Variant.standard,
                appBrightness: Theme.of(context).brightness,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(['You played $san', ?evals].join(' · ')),
                const SizedBox(height: 16.0),
                const Text('What went wrong?', style: Styles.sectionTitle),
                const SizedBox(height: 10.0),
                Wrap(
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: [
                    for (final tag in tags)
                      FilterChip(
                        key: ValueKey('to-tag-${tag.id}'),
                        label: Text(tag.label),
                        selected: selected.contains(tag.id),
                        onSelected: (on) => onToggle(tag.id, on),
                      ),
                  ],
                ),
                const SizedBox(height: 12.0),
                TextField(
                  controller: note,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: 'Why? A note for later (optional)',
                  ),
                ),
                const SizedBox(height: 16.0),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: saving ? null : onDismiss,
                        child: const Text('Not a mistake'),
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('to-tag-save'),
                        onPressed: saving || selected.isEmpty ? null : onTag,
                        child: const Text('Tag · next'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
