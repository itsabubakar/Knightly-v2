import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:material_ui/material_ui.dart';

/// The height kept for an [ActionDock] on a game screen, so that the board doesn't move when one
/// appears (the largest dock: a title, a line and a row of buttons).
const kActionDockHeight = 124.0;

/// A button of an [ActionDock]: the primary one is filled with ink, the others outlined.
typedef ActionDockButton = ({String label, VoidCallback? onPressed, Key? key});

/// The action dock (Minimal Mono): the one strip of a game screen for whatever asks for an answer
/// (an offer, a move to confirm, an opponent who left, the result...). A raised strip with an ink
/// rule on top, docked above the bottom bar: the board and the players never move, and nothing is
/// clipped.
///
/// The [buttons] share the width, the first one (the primary) on the left.
class const ActionDock({
  required final String title,

  /// A short value at the end of the title, in mono (a countdown, a move).
  final String? trailing,
  final String? subtitle,

  /// A thin cobalt progress line under the text (a countdown), from 0 to 1.
  final double? progress,
  final List<ActionDockButton> buttons = const [],

  /// Tapping the dock outside its buttons (e.g. the result, to see it again).
  final VoidCallback? onTap,
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    return Material(
      color: scheme.surfaceContainer,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: scheme.onSurface)),
          ),
          padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 14.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: Mono.serif,
                        fontSize: 18,
                        height: 1.2,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8.0),
                    Text(
                      trailing!,
                      style: TextStyle(
                        fontFamily: Mono.mono,
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3.0),
                  child: Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ),
              if (progress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10.0),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 2,
                    borderRadius: BorderRadius.zero,
                  ),
                ),
              if (buttons.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12.0),
                  child: Row(
                    children: [
                      for (final (index, button) in buttons.indexed) ...[
                        if (index > 0) const SizedBox(width: 8.0),
                        Expanded(
                          child: SizedBox(
                            height: 40,
                            child: index == 0
                                ? FilledButton(
                                    key: button.key,
                                    style: _style,
                                    onPressed: button.onPressed,
                                    child: _ButtonLabel(button.label),
                                  )
                                : OutlinedButton(
                                    key: button.key,
                                    style: _style,
                                    onPressed: button.onPressed,
                                    child: _ButtonLabel(button.label),
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static const _style = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(0, 40)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8.0)),
    textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
  );
}

/// A label that shrinks rather than wraps, so that long labels fit half the dock.
class const _ButtonLabel(final String label) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1));
  }
}
