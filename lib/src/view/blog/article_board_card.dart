import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/blog/article_embed.dart';
import 'package:lichess_mobile/src/model/settings/board_preferences.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/styles/styles.dart';
import 'package:lichess_mobile/src/tab_navigation.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/study/study_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// A lichess game or study chapter in a blog post: the players and result, the board at the move
/// the post points to, buttons (or a swipe) to step through the moves, and a way into the analysis
/// board. A link to it when it can't be loaded.
class const ArticleBoardCard(final ArticleEmbed embed, {super.key}) extends ConsumerStatefulWidget {
  @override
  ConsumerState<ArticleBoardCard> createState() => _ArticleBoardCardState();
}

class _ArticleBoardCardState() extends ConsumerState<ArticleBoardCard> {
  /// The ply shown; null until the game is loaded (then the post's, or the start).
  int? _ply;

  void _go(int ply, int last) => setState(() => _ply = ply.clamp(0, last));

  void _openAnalysis() {
    final navigator = Navigator.of(context);
    switch (widget.embed) {
      case EmbeddedGame(:final id):
        navigator.pushHidingTabBar(
          AnalysisScreen.buildRoute(
            AnalysisOptions.archivedGame(
              orientation: switch (widget.embed) {
                EmbeddedGame(flipped: true) => Side.black,
                _ => Side.white,
              },
              initialMoveCursor: _ply,
              gameId: id,
            ),
          ),
        );
      case EmbeddedStudy(:final study, :final chapter):
        navigator.pushHidingTabBar(StudyScreen.buildRoute((id: study, initialChapter: chapter)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final boardPrefs = ref.watch(boardPreferencesProvider);
    final loaded = ref.watch(articleEmbedProvider(widget.embed));

    if (loaded case AsyncError()) {
      final url = widget.embed.pgnUri.replace(
        path: switch (widget.embed) {
          EmbeddedGame(:final id) => '/$id',
          EmbeddedStudy(:final study, :final chapter) => '/study/$study/$chapter',
        },
        queryParameters: {},
      );
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: () => launchUrl(url),
          child: const Text('Open the game on lichess.org'),
        ),
      );
    }

    final game = loaded.value;
    final last = game == null ? 0 : game.moves.length;
    final ply = game == null ? 0 : (_ply ?? widget.embed.ply ?? 0).clamp(0, last);
    final position = game?.positions[ply] ?? Chess.initial;
    final moveLabel = game != null && ply > 0
        ? '${game.positions[ply - 1].fullmoves}${game.positions[ply - 1].turn == Side.white ? '.' : '…'}'
              '${game.moves[ply - 1].san}'
        : 'Start';
    final comment = game != null && ply > 0 ? game.comments[ply - 1] : null;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8.0),
      padding: const EdgeInsets.only(top: 10.0, bottom: 12.0),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: scheme.onSurface),
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  // A study chapter: its name over the board (its players are rarely set).
                  switch (game) {
                    null => ' ',
                    final game when widget.embed is EmbeddedStudy => game.event ?? 'Study',
                    final game => '${game.white} – ${game.black}',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: Mono.serif, fontSize: 15, color: scheme.onSurface),
                ),
              ),
              if (game != null)
                Text(
                  [
                    if (game.result != '*') game.result.replaceAll('1/2', '½').replaceAll('-', '–'),
                    if (widget.embed is EmbeddedGame) ...[?game.speed, ?game.event],
                  ].join(' · '),
                  style: muted,
                ),
            ],
          ),
          const SizedBox(height: 10.0),
          LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              onHorizontalDragEnd: game == null
                  ? null
                  : (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity < 0) _go(ply + 1, last);
                      if (velocity > 0) _go(ply - 1, last);
                    },
              child: StaticChessboard(
                size: constraints.maxWidth,
                fen: position.fen,
                orientation: switch (widget.embed) {
                  EmbeddedGame(flipped: true) => Side.black,
                  _ => Side.white,
                },
                lastMove: game != null && ply > 0 ? game.moves[ply - 1].move : null,
                settings: StaticChessboardSettings(
                  pieceAssets: boardPrefs.pieceSet.assets,
                  colorScheme: boardPrefs.boardTheme.colors,
                  brightness: boardPrefs.effectiveBrightness(Theme.of(context).brightness),
                  contrast: boardPrefs.contrast,
                  hue: boardPrefs.hue,
                  borderRadius: Styles.boardBorderRadius,
                  animationDuration: const Duration(milliseconds: 150),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6.0),
          Row(
            children: [
              IconButton(
                tooltip: 'First move',
                icon: const Icon(Icons.skip_previous),
                onPressed: game != null && ply > 0 ? () => _go(0, last) : null,
              ),
              IconButton(
                tooltip: 'Previous move',
                icon: const Icon(Icons.chevron_left),
                onPressed: game != null && ply > 0 ? () => _go(ply - 1, last) : null,
              ),
              IconButton(
                tooltip: 'Next move',
                icon: const Icon(Icons.chevron_right),
                onPressed: game != null && ply < last ? () => _go(ply + 1, last) : null,
              ),
              IconButton(
                tooltip: 'Last move',
                icon: const Icon(Icons.skip_next),
                onPressed: game != null && ply < last ? () => _go(last, last) : null,
              ),
              const Spacer(),
              if (game != null)
                Text(
                  '$moveLabel · move $ply of $last',
                  style: muted.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
            ],
          ),
          if (comment != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6.0),
              child: Text(
                comment,
                style: TextStyle(
                  fontFamily: Mono.serif,
                  fontStyle: FontStyle.italic,
                  fontSize: 14,
                  color: scheme.onSurface,
                ),
              ),
            ),
          Row(
            children: [
              Expanded(child: Text(game?.opening ?? '', style: muted)),
              TextButton(onPressed: _openAnalysis, child: const Text('Open in analysis →')),
            ],
          ),
        ],
      ),
    );
  }
}
