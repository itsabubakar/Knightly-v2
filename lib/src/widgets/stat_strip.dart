import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:material_ui/material_ui.dart';

/// A number of a [StatStrip] and its label ("1512" / "Rapid").
typedef StatStripItem = ({String value, String label});

/// Numbers side by side between an ink rule and a hairline (Minimal Mono): each in the serif over
/// its label, sharing the width.
class const StatStrip({
  required final List<StatStripItem> stats,

  /// The size of the numbers.
  final double valueSize = 22,

  /// Whether a hairline separates the numbers (the weekly review's grids).
  final bool dividers = false,
  super.key,
}) extends StatelessWidget {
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
      child: Row(
        children: [
          for (final (i, (:value, :label)) in stats.indexed)
            Expanded(
              child: Container(
                decoration: dividers && i > 0
                    ? BoxDecoration(
                        border: Border(left: BorderSide(color: scheme.outlineVariant)),
                      )
                    : null,
                padding: EdgeInsets.only(
                  top: 12.0,
                  bottom: 11.0,
                  right: 6.0,
                  left: dividers && i > 0 ? 12.0 : 0.0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        value,
                        style: TextStyle(
                          fontFamily: Mono.serif,
                          fontSize: valueSize,
                          height: 1.0,
                          color: scheme.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
