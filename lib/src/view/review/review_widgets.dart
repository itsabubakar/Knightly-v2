import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/game/game_repository_providers.dart';
import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:lichess_mobile/src/widgets/board_thumbnail.dart';
import 'package:material_ui/material_ui.dart';

/// The progress line of the weekly review: one segment per step, cobalt up to [step].
class const ReviewProgress({required final int step, final int of = 6, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Row(
      key: const ValueKey('review-progress'),
      children: [
        for (var i = 1; i <= of; i++) ...[
          if (i > 1) const SizedBox(width: 4.0),
          Expanded(
            child: Container(height: 3.0, color: i <= step ? scheme.primary : scheme.outline),
          ),
        ],
      ],
    );
  }
}

/// The step of the weekly review, on the right of its app bar: "1 of 6 · Look back".
class const ReviewStepLabel(final String text, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 16.0),
      child: Center(
        child: Text(
          text,
          style: TextStyle(fontSize: 13.5, color: ColorScheme.of(context).onSurface),
        ),
      ),
    );
  }
}

/// The big serif title of a screen of the review ("Your week."), and the muted [lead] under it.
class const ReviewTitle(final String text, {final String? lead, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: lead == null ? 16.0 : 6.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TextStyle(
              fontFamily: Mono.serif,
              fontSize: 34,
              height: 1.05,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.3,
              color: scheme.onSurface,
            ),
          ),
          if (lead != null) ...[
            const SizedBox(height: 10.0),
            Text(lead!, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

/// How full a [MonoCheck] is.
enum MonoCheckState() {
  /// An empty circle.
  off,

  /// Half filled: started.
  part,

  /// Filled with the ink, ticked: done.
  on,

  /// Filled with cobalt, ticked: done in the review, or chosen.
  accent,
}

/// The round check of a row (Minimal Mono): empty, half, ticked in ink, or ticked in cobalt.
class const MonoCheck(final MonoCheckState state, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final fill = switch (state) {
      MonoCheckState.on => scheme.onSurface,
      MonoCheckState.accent => scheme.primary,
      _ => null,
    };
    return Container(
      width: 22.0,
      height: 22.0,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill,
        border: Border.all(color: fill ?? scheme.onSurface, width: 1.5),
      ),
      padding: state == MonoCheckState.part ? const EdgeInsets.all(3.0) : null,
      child: switch (state) {
        MonoCheckState.off => null,
        MonoCheckState.part => ClipOval(
          child: Row(
            children: [
              Expanded(child: ColoredBox(color: scheme.onSurface)),
              const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
        MonoCheckState.on ||
        MonoCheckState.accent => Icon(Icons.check, size: 14.0, color: scheme.surface),
      },
    );
  }
}

/// A row of a list (Minimal Mono): a hairline below, a bold title over a muted line, a leading and
/// a trailing widget.
class const MonoRow({
  required final String title,
  final Widget? leading,

  /// After the title, on its line: a small badge.
  final Widget? badge,
  final String? subtitle,

  /// After [subtitle], in the text colour: what matters in the line.
  final String? emphasis,
  final Widget? trailing,
  final VoidCallback? onTap,

  /// Done: the title is struck through.
  final bool done = false,

  /// Not yet: the title is muted (the games up next).
  final bool muted = false,

  /// Under the lines: tags, a progress line.
  final Widget? below,

  /// Whether to draw the hairline below.
  final bool divider = true,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final mutedStyle = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        padding: const EdgeInsets.symmetric(vertical: 10.0),
        decoration: divider
            ? BoxDecoration(
                border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
              )
            : null,
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14.0)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: title,
                      children: [
                        if (badge != null) ...[
                          const WidgetSpan(child: SizedBox(width: 6.0)),
                          WidgetSpan(alignment: PlaceholderAlignment.middle, child: badge!),
                        ],
                      ],
                    ),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: done || muted ? scheme.onSurfaceVariant : scheme.onSurface,
                      decoration: done ? TextDecoration.lineThrough : null,
                      decorationColor: scheme.outline,
                    ),
                  ),
                  if (subtitle != null || emphasis != null)
                    Text.rich(
                      TextSpan(
                        text: subtitle,
                        children: [
                          if (emphasis != null)
                            TextSpan(
                              text: subtitle == null ? emphasis : ' · $emphasis',
                              style: TextStyle(color: scheme.onSurface),
                            ),
                        ],
                      ),
                      style: mutedStyle,
                    ),
                  if (below != null) ...[const SizedBox(height: 6.0), below!],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 14.0), trailing!],
          ],
        ),
      ),
    );
  }
}

/// The cobalt word at the end of a [MonoRow]: "Review", "Start".
class const MonoRowAction(final String label, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        color: ColorScheme.of(context).primary,
        fontWeight: FontWeight.w700,
        fontSize: 13.5,
      ),
    );
  }
}

/// The small cobalt badge after a row's title: "FOCUS".
class const MonoBadge(final String label, {super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: const BorderRadius.all(Radius.circular(2.0)),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          height: 1.3,
          color: scheme.onPrimary,
        ),
      ),
    );
  }
}

/// A pill to choose (Minimal Mono): outlined, filled with the ink when [selected].
class const MonoChip({
  required final String label,
  required final bool selected,
  required final VoidCallback onTap,
  final bool small = false,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Container(
          padding: small
              ? const EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0)
              : const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
          decoration: ShapeDecoration(
            shape: StadiumBorder(
              side: BorderSide(color: selected ? scheme.onSurface : scheme.outline),
            ),
            color: selected ? scheme.onSurface : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: small ? 12.5 : 13,
              fontWeight: FontWeight.w500,
              color: selected ? scheme.surface : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// How a [BlockButton] looks.
enum BlockButtonKind() {
  filled,
  outlined,
  text,
}

/// A button as wide as the content (Minimal Mono): ink filled, outlined, or cobalt text.
class const BlockButton({
  required final String label,
  required final VoidCallback? onPressed,
  final BlockButtonKind kind = BlockButtonKind.filled,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final child = Text(label);
    return SizedBox(
      width: double.infinity,
      child: switch (kind) {
        BlockButtonKind.filled => FilledButton(onPressed: onPressed, child: child),
        BlockButtonKind.outlined => OutlinedButton(onPressed: onPressed, child: child),
        BlockButtonKind.text => TextButton(onPressed: onPressed, child: child),
      },
    );
  }
}

/// A tag's moves this week against its usual week: a bar for this week, a tick for the usual,
/// on the same [scale] for every tag of a list.
class const TagWeekBar({
  required final int thisWeek,
  required final double usual,
  required final double scale,
  final bool accent = false,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    const width = 54.0;
    double at(double value) => scale <= 0 ? 0 : (value / scale).clamp(0.0, 1.0) * width;
    return SizedBox(
      width: width,
      height: 12.0,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 3.0,
            height: 6.0,
            child: ColoredBox(color: scheme.outlineVariant),
          ),
          Positioned(
            left: 0,
            top: 3.0,
            height: 6.0,
            width: at(thisWeek.toDouble()),
            child: ColoredBox(color: accent ? scheme.primary : scheme.onSurface),
          ),
          Positioned(
            left: (at(usual) - 1.0).clamp(0.0, width - 2.0),
            top: 0,
            width: 2.0,
            height: 12.0,
            child: ColoredBox(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// A move of one of the user's games as a 48 pixel board: the position after it, with the move.
///
/// [ply] is the number of moves up to and including the move.
class const MoveThumbnail({
  required final GameId gameId,
  required final int ply,
  required final Side orientation,
  final double size = 48.0,
  super.key,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final game = ref.watch(archivedGameProvider(gameId)).value;
    final step = game == null || ply < 0 || ply >= game.steps.length ? null : game.steps[ply];
    if (step == null) return SizedBox.square(dimension: size);
    return BoardThumbnail(
      size: size,
      orientation: orientation,
      fen: step.position.fen,
      lastMove: step.sanMove?.move,
      animationDuration: Duration.zero,
    );
  }
}
