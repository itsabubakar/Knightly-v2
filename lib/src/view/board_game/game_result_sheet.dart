import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/account/account_preferences.dart';
import 'package:lichess_mobile/src/model/board_api/board_game_controller.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/perf.dart';
import 'package:lichess_mobile/src/model/common/speed.dart';
import 'package:lichess_mobile/src/model/game/game_socket_events.dart';
import 'package:lichess_mobile/src/model/game/game_start.dart';
import 'package:lichess_mobile/src/model/progression/progression.dart';
import 'package:lichess_mobile/src/service/server_analysis_service.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/widgets/feedback.dart';
import 'package:material_ui/material_ui.dart';

/// The end of a game (option A of the design): the result over the final position, a strip of
/// numbers, the XP with the level bar, "Review this game" as a task, then Rematch, Analyse and New
/// opponent.
///
/// With ratings hidden ("Show ratings: No"), the strip shows the accuracy, the moves, the time used
/// and the XP instead of the rating: no rating anywhere.
class const BoardGameResultSheet({
  required final BoardGameState game,

  /// The result line, as lichess words it ("0-1 · White resigned").
  required final String result,

  /// What the game gave the user's progression; null when it doesn't count.
  required final Future<GameXpAward?> award,

  /// The user's rating change, once lichess has it.
  required final ValueListenable<int?> myRatingDiff,
  final VoidCallback? onRematch,

  /// Opens the analysis board; null when there's nothing to analyse (aborted).
  final VoidCallback? onAnalyse,
  final VoidCallback? onNewOpponent,
  final VoidCallback? onBackToTournament,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = ColorScheme.of(context);
    final mySide = game.mySide;
    final aborted = !game.wasPlayed;
    // At the end of a game, ratings show unless they're hidden everywhere.
    final showRatings = switch (ref.watch(showRatingsPrefProvider)) {
      AsyncData(:final value) => value != ShowRatings.no,
      _ => false,
    };
    final score = switch (game.winner) {
      Side.white => '1–0',
      Side.black => '0–1',
      null => aborted ? '–' : '½–½',
    };
    final headline = aborted
        ? 'Game aborted.'
        : mySide == null
        ? switch (game.winner) {
            Side.white => 'White won.',
            Side.black => 'Black won.',
            null => 'Draw.',
          }
        : game.winner == null
        ? 'Draw.'
        : game.winner == mySide
        ? 'You won.'
        : 'You lost.';
    final speed = Speed.values.firstWhereOrNull((speed) => speed.name == game.speed);
    final perf = speed != null ? Perf.fromVariantAndSpeed(game.variant, speed) : null;

    // The user's moves, and the time they used (of the time they had, increments included).
    final plies = game.moves.length;
    final myMoves = mySide == null
        ? 0
        : mySide == Side.white
        ? (plies + 1) ~/ 2
        : plies ~/ 2;
    final clock = game.clock;
    final left = mySide != null ? game.timeLeft(mySide, DateTime.now()) : null;
    final timeUsed = clock != null && left != null
        ? clock.initial + clock.increment * myMoves - left
        : null;

    final myRating = mySide != null ? game.player(mySide).rating : null;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 4.0, 20.0, 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The score in the serif, then the result and how.
            Row(
              children: [
                Text(
                  score,
                  style: TextStyle(
                    fontFamily: Mono.serif,
                    fontSize: 44,
                    height: 1.0,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(width: 16.0),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        style: TextStyle(
                          fontFamily: Mono.serif,
                          fontSize: 22,
                          color: scheme.onSurface,
                        ),
                      ),
                      Text(
                        result,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                      if (perf != null && clock != null)
                        Text(
                          '${perf.title} ${clock.initial.inMinutes}+${clock.increment.inSeconds}',
                          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                        )
                      // Knightly: how long a correspondence game lasted.
                      else if (clock == null && !aborted)
                        if (ref.watch(gameStartProvider(game.id)).value case final startedAt?)
                          Text(
                            [
                              ?perf?.title,
                              '${(plies + 1) ~/ 2} moves',
                              gameLasted(startedAt, DateTime.now()),
                            ].join(' · '),
                            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                          ),
                    ],
                  ),
                ),
              ],
            ),
            if (!aborted && mySide != null) ...[
              const SizedBox(height: 16.0),
              FutureBuilder<GameXpAward?>(
                future: award,
                builder: (context, snapshot) {
                  final award = snapshot.data;
                  final xp = Text(award != null ? '+${award.xp}' : '–');
                  return _StatStrip(
                    stats: [
                      if (showRatings && myRating != null && game.rated)
                        (
                          value: ValueListenableBuilder<int?>(
                            valueListenable: myRatingDiff,
                            builder: (context, diff, _) => Text('${myRating + (diff ?? 0)}'),
                          ),
                          label: ValueListenableBuilder<int?>(
                            valueListenable: myRatingDiff,
                            builder: (context, diff, _) => Text(
                              [
                                ?perf?.title,
                                if (diff != null && diff > 0)
                                  '+$diff'
                                else if (diff == 0)
                                  '±0'
                                else if (diff != null)
                                  '$diff',
                              ].join(' '),
                            ),
                          ),
                        )
                      else if (!showRatings) ...[
                        (
                          value: _AccuracyStat(gameId: game.id, mySide: mySide, isLabel: false),
                          label: _AccuracyStat(gameId: game.id, mySide: mySide, isLabel: true),
                        ),
                        (value: Text('$myMoves'), label: const Text('moves')),
                        if (timeUsed != null && clock != null)
                          (
                            value: Text(_clockText(timeUsed)),
                            label: Text('time used of ${_clockText(clock.initial)}'),
                          ),
                      ],
                      (
                        value: xp,
                        label: Text(
                          showRatings && award != null
                              ? 'XP · Level ${award.after.level.number}'
                              : 'XP',
                        ),
                      ),
                      if (showRatings)
                        (
                          value: _AccuracyStat(gameId: game.id, mySide: mySide, isLabel: false),
                          label: _AccuracyStat(gameId: game.id, mySide: mySide, isLabel: true),
                        ),
                    ],
                  );
                },
              ),
              // The level, and how far to the next.
              FutureBuilder<GameXpAward?>(
                future: award,
                builder: (context, snapshot) {
                  final award = snapshot.data;
                  if (award == null) return const SizedBox(height: 8.0);
                  final level = award.after.level;
                  final levelUp = level.number > award.before.number;
                  final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
                  return Padding(
                    padding: const EdgeInsets.only(top: 12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: levelUp ? 'Level up! ' : '',
                                      style: TextStyle(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    TextSpan(
                                      text:
                                          '${level.totalXp - level.startXp} / '
                                          '${level.nextLevelXp - level.startXp} XP',
                                    ),
                                    if (!showRatings) TextSpan(text: ' · Level ${level.number}'),
                                  ],
                                ),
                                style: muted,
                              ),
                            ),
                            Text(
                              '${level.xpToNextLevel} to Level ${level.number + 1}',
                              style: muted,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6.0),
                        // Fills up from where the level was before the game.
                        TweenAnimationBuilder<double>(
                          tween: Tween(
                            begin: levelUp ? 0 : award.before.progress,
                            end: level.progress,
                          ),
                          duration: const Duration(milliseconds: 900),
                          curve: Curves.easeOutCubic,
                          builder: (context, progress, _) => LinearProgressIndicator(
                            value: progress,
                            minHeight: 2,
                            borderRadius: BorderRadius.zero,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            // Review this game: a task, like those of Today's training.
            if (onAnalyse != null && mySide != null) ...[
              const SizedBox(height: 6.0),
              ListTile(
                key: const ValueKey('review-this-game'),
                contentPadding: EdgeInsets.zero,
                onTap: onAnalyse,
                leading: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.onSurface, width: 1.5),
                  ),
                ),
                title: const Text(
                  'Review this game',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text("Tag moves, go through to the end · Today's training"),
                trailing: Icon(Icons.chevron_right, color: scheme.outline),
              ),
            ],
            if (onRematch != null) ...[
              const SizedBox(height: 6.0),
              FilledButton(onPressed: onRematch, child: const Text('Rematch')),
            ],
            const SizedBox(height: 8.0),
            Row(
              children: [
                if (onAnalyse != null)
                  Expanded(
                    child: OutlinedButton(onPressed: onAnalyse, child: const Text('Analyse')),
                  ),
                if (onAnalyse != null && (onNewOpponent != null || onBackToTournament != null))
                  const SizedBox(width: 8.0),
                if (onBackToTournament != null)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onBackToTournament,
                      child: const FittedBox(child: Text('Back to tournament')),
                    ),
                  )
                else if (onNewOpponent != null)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onNewOpponent,
                      child: const Text('New opponent'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "8:12": minutes and seconds (hours first when there are some).
String _clockText(Duration duration) {
  final seconds = duration.inSeconds.clamp(0, 359999);
  final mm = (seconds ~/ 60) % 60;
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600 ? '${seconds ~/ 3600}:${mm.toString().padLeft(2, '0')}:$ss' : '$mm:$ss';
}

typedef _Stat = ({Widget value, Widget label});

/// The numbers of the sheet between an ink rule and a hairline, as on the Today card.
class const _StatStrip({required final List<_Stat> stats}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return DecoratedBox(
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
            for (final (index, stat) in stats.indexed) ...[
              if (index > 0) VerticalDivider(width: 1, color: scheme.outlineVariant),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(index == 0 ? 0.0 : 10.0, 12.0, 6.0, 11.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DefaultTextStyle.merge(
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: Mono.serif,
                          fontSize: 26,
                          height: 1.0,
                          color: scheme.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: stat.value,
                        ),
                      ),
                      const SizedBox(height: 4.0),
                      DefaultTextStyle.merge(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                        child: stat.label,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The accuracy of the game, made on the phone: "Analyse" (in cobalt) until it's analysed, then
/// the user's accuracy and the opponent's. Tapping "Analyse" runs the quick pass, in a few
/// seconds. As the value or the label of a stat ([isLabel]).
class const _AccuracyStat({
  required final GameId gameId,
  required final Side mySide,
  required final bool isLabel,
}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<_AccuracyStat> createState() => _AccuracyStatState();
}

class _AccuracyStatState() extends ConsumerState<_AccuracyStat> {
  ServerAnalysisSource get _source => ServerAnalysisSource.game(gameId: widget.gameId);

  @override
  void initState() {
    super.initState();
    // An analysis saved earlier shows at once (nothing runs).
    if (!widget.isLabel) {
      unawaited(ref.read(serverAnalysisServiceProvider).restoreLocalAnalysis(widget.gameId));
    }
  }

  Future<void> _analyse() async {
    try {
      await ref.read(serverAnalysisServiceProvider).requestAnalysis(_source);
    } catch (_) {
      if (mounted) {
        showSnackBar(context, 'Could not analyse the game.', type: SnackBarType.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(serverAnalysisServiceProvider);
    final scheme = ColorScheme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([service.lastAnalysisEvent, service.currentAnalysis]),
      builder: (context, _) {
        final event = switch (service.lastAnalysisEvent.value) {
          (final source, final event) when source == _source => event,
          _ => null,
        };
        final ServerAnalysis? analysis = event != null && event.isAnalysisComplete
            ? event.analysis
            : null;
        final mine = analysis == null
            ? null
            : widget.mySide == Side.white
            ? analysis.white.accuracy
            : analysis.black.accuracy;
        final theirs = analysis == null
            ? null
            : widget.mySide == Side.white
            ? analysis.black.accuracy
            : analysis.white.accuracy;
        final analysing = mine == null && service.currentAnalysis.value == _source;
        if (widget.isLabel) {
          return Text(
            mine != null
                ? (theirs != null ? 'accuracy · $theirs %' : 'accuracy')
                : analysing
                ? 'on your phone'
                : 'to see accuracy',
          );
        }
        if (mine != null) return Text('$mine %');
        if (analysing) {
          return Text('Analysing…', style: TextStyle(fontSize: 18, color: scheme.onSurfaceVariant));
        }
        return GestureDetector(
          key: const ValueKey('analyse-accuracy'),
          onTap: _analyse,
          child: Text('Analyse', style: TextStyle(color: scheme.primary)),
        );
      },
    );
  }
}
