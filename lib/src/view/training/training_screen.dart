import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/review/insights.dart';
import 'package:lichess_mobile/src/model/training/mistake_puzzles.dart';
import 'package:lichess_mobile/src/model/training/training_cards.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/utils/navigation.dart';
import 'package:lichess_mobile/src/view/training/puzzle_detail_screen.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:lichess_mobile/src/widgets/platform.dart';
import 'package:material_ui/material_ui.dart';

/// The phase of the game a puzzle's position is in, from its FEN's move number.
GamePhase _phaseOf(TrainingCard card) {
  final fields = card.fen.split(' ');
  final move = fields.length > 5 ? int.tryParse(fields[5]) ?? 1 : 1;
  final blackToPlay = fields.length > 1 && fields[1] == 'b';
  // The ply of the move to find (1-based), as phaseOfPly counts.
  return phaseOfPly((move - 1) * 2 + (blackToPlay ? 2 : 1));
}

/// From your games: the puzzles made from the user's games, by phase of the game, each with its
/// board and record. At the bottom, a look through the recent games for new ones.
class const FromYourGamesScreen({super.key}) extends ConsumerStatefulWidget {
  static Route<void> buildRoute() => buildScreenRoute(screen: const FromYourGamesScreen());

  @override
  ConsumerState<FromYourGamesScreen> createState() => _FromYourGamesScreenState();
}

class _FromYourGamesScreenState() extends ConsumerState<FromYourGamesScreen> {
  /// The phase shown; null for all.
  GamePhase? _phase;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    // New mistakes from the recent games, once a session.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_scan(quietly: true)));
  }

  Future<void> _scan({bool quietly = false}) async {
    setState(() => _scanning = true);
    final found = await ref.read(mistakePuzzleServiceProvider).scanRecentGames(now: !quietly);
    if (!mounted) return;
    setState(() => _scanning = false);
    ref.invalidate(yourPuzzlesProvider);
    ref.invalidate(trainingSummaryProvider);
    if (quietly && found == 0) return;
    showSnackBar(
      context,
      found == 0
          ? 'No new mistakes with one clear answer in your recent games.'
          : '$found new ${found == 1 ? 'puzzle' : 'puzzles'} from your games.',
      type: found == 0 ? SnackBarType.info : SnackBarType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allPuzzleCardsProvider).value ?? const IListConst<TrainingCard>([]);
    final cards = all.where((card) => card.kind == TrainingKind.mistake).toList();
    final shown = _phase == null ? cards : cards.where((c) => _phaseOf(c) == _phase).toList();
    final scheme = ColorScheme.of(context);
    final now = DateTime.now();
    return PlatformScaffold(
      appBar: const PlatformAppBar(centerTitle: true, title: Text('From your games')),
      body: ListView(
        children: [
          if (cards.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SegmentedButton<GamePhase?>(
                key: const ValueKey('from-games-phase'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: null, label: Text('All')),
                  ButtonSegment(value: GamePhase.opening, label: Text('Opening')),
                  ButtonSegment(value: GamePhase.middlegame, label: Text('Middle')),
                  ButtonSegment(value: GamePhase.endgame, label: Text('Endgame')),
                ],
                selected: {_phase},
                onSelectionChanged: (values) => setState(() => _phase = values.first),
              ),
            ),
          if (cards.isEmpty)
            Padding(
              padding: Styles.bodyPadding,
              child: Text(
                'Your mistakes and blunders with one clear answer become puzzles: from the games '
                'you analyse, and from your recent rapid and slower games.',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            )
          else if (shown.isEmpty)
            Padding(
              padding: Styles.bodyPadding,
              child: Text('No puzzles here.', style: TextStyle(color: scheme.onSurfaceVariant)),
            )
          else
            ListSection(
              hasLeading: true,
              children: [
                for (final card in shown)
                  PuzzleCardTile(card, now: now, key: ValueKey('from-games-${card.id}')),
              ],
            ),
          ListSection(
            hasLeading: true,
            children: [
              ListTile(
                key: const ValueKey('from-games-scan'),
                leading: _scanning
                    ? const SizedBox.square(
                        dimension: 24,
                        child: Padding(
                          padding: EdgeInsets.all(3),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : const Icon(Icons.search),
                title: Text(_scanning ? 'Looking through your games…' : 'Look for mistakes now'),
                subtitle: const Text('In your recent rapid and slower games'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _scanning ? null : () => unawaited(_scan()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
