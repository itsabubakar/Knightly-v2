import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_report.dart';
import 'package:lichess_mobile/src/model/game/player.dart';
import 'package:lichess_mobile/src/model/local_analysis/local_analysis.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/widgets/list.dart';
import 'package:material_ui/material_ui.dart';

/// The results of a game's computer analysis (Minimal Mono): each player's accuracy in a ring
/// with their errors, the moves by category, the key moments and the accuracy by phase. The
/// judgements in their colours (lichess's).
class const AnalysisResults({
  required final AnalysisReport report,
  required final PlayersAnalysis playersAnalysis,
  required final String whiteName,
  required final String blackName,

  /// Goes to the move at this index of the main line.
  required final void Function(int index) onJumpToMove,

  /// Whether to hide the evaluations and the engine's moves in the key moments: the user's own
  /// game, until they have reviewed it. The judgements stay.
  final bool hideEngine = false,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final brightness = Theme.of(context).brightness;
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    Color colorOf(MoveCategory category) => judgementColor(category, brightness);

    Widget player(String name, PlayerAnalysis analysis, ReportPlayer numbers) {
      final accuracy = analysis.accuracy;
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
            const SizedBox(height: 8.0),
            // The accuracy in a thin cobalt ring, filled to it.
            SizedBox.square(
              dimension: 64,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: (accuracy ?? 0) / 100,
                    strokeWidth: 2,
                    backgroundColor: scheme.outlineVariant,
                  ),
                  Center(
                    child: Text(
                      accuracy != null ? '$accuracy' : '–',
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 24,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6.0),
            Text('accuracy', style: muted),
            const SizedBox(height: 2.0),
            Text.rich(
              TextSpan(
                children: [
                  for (final (index, category) in const [
                    MoveCategory.inaccuracy,
                    MoveCategory.mistake,
                    MoveCategory.blunder,
                  ].indexed) ...[
                    if (index > 0) const TextSpan(text: ' · '),
                    TextSpan(
                      text: '${numbers.counts[category]} ${category.symbol}',
                      style: TextStyle(
                        color: numbers.counts[category] == 0
                            ? scheme.onSurfaceVariant
                            : colorOf(category),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              style: muted,
            ),
          ],
        ),
      );
    }

    // A row of a table: a label, then the numbers of white and black.
    Widget tableRow(Widget label, String white, String black, {Color? color, bool header = false}) {
      final style = header
          ? muted
          : TextStyle(
              fontFamily: Mono.serif,
              fontSize: 17,
              color: color ?? scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            );
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 7.0),
        decoration: header
            ? null
            : BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
        child: Row(
          children: [
            Expanded(child: label),
            SizedBox(
              width: 64,
              child: Text(white, textAlign: TextAlign.end, style: style),
            ),
            SizedBox(
              width: 64,
              child: Text(black, textAlign: TextAlign.end, style: style),
            ),
          ],
        ),
      );
    }

    String evalText(double? pawns, int? mate) => mate != null
        ? '#$mate'
        : pawns == null
        ? '?'
        : pawns > 0
        ? '+${pawns.toStringAsFixed(1)}'
        : pawns.toStringAsFixed(1).replaceFirst('-', '−');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              player(whiteName, playersAnalysis.white, report.white),
              const SizedBox(width: 16.0),
              player(blackName, playersAnalysis.black, report.black),
            ],
          ),
          const SizedBox(height: 20.0),
          // The moves by category.
          const ListSectionHeader(title: Text('Moves')),
          tableRow(const SizedBox.shrink(), 'White', 'Black', header: true),
          for (final category in MoveCategory.values)
            tableRow(
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: colorOf(category), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8.0),
                  Text(category.label),
                ],
              ),
              '${report.white.counts[category]}',
              '${report.black.counts[category]}',
              color: colorOf(category),
            ),
          if (report.keyMoments.isNotEmpty) ...[
            const SizedBox(height: 20.0),
            ListSectionHeader(
              title: const Text('Key moments'),
              trailing: Text('${report.keyMoments.length}'),
            ),
            for (final moment in report.keyMoments)
              InkWell(
                key: ValueKey('key-moment-${moment.index}'),
                onTap: () => onJumpToMove(moment.index),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10.0),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: scheme.outlineVariant)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 92,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: moment.label,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              TextSpan(
                                text: moment.category.symbol,
                                style: TextStyle(
                                  color: colorOf(moment.category),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              hideEngine
                                  ? moment.category.label
                                  : '${moment.category.label} · '
                                        '${evalText(moment.pawnsBefore, moment.mateBefore)} → '
                                        '${evalText(moment.pawnsAfter, moment.mateAfter)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colorOf(moment.category),
                              ),
                            ),
                            if (hideEngine && moment.comment != null
                                    ? withoutBestMove(moment.comment!)
                                    : moment.comment
                                case final comment?)
                              Text(comment, style: muted),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: scheme.outline),
                    ],
                  ),
                ),
              ),
          ],
          if (report.white.middlegame != null || report.black.middlegame != null) ...[
            const SizedBox(height: 20.0),
            const ListSectionHeader(title: Text('Accuracy by phase')),
            tableRow(const SizedBox.shrink(), 'White', 'Black', header: true),
            for (final (label, white, black) in [
              ('Opening', report.white.opening, report.black.opening),
              ('Middlegame', report.white.middlegame, report.black.middlegame),
              ('Endgame', report.white.endgame, report.black.endgame),
            ])
              if (white != null || black != null)
                tableRow(
                  Text(label),
                  white != null ? '$white %' : '–',
                  black != null ? '$black %' : '–',
                ),
          ],
        ],
      ),
    );
  }
}

/// The colour of the dot on the evaluation graph for each move of [report] (null for a move
/// without a judgement).
IList<Color?> analysisGraphDots(AnalysisReport report, Brightness brightness) => [
  for (final move in report.moves)
    if (move.category.isError) judgementColor(move.category, brightness) else null,
].lock;
