import 'package:lichess_mobile/src/styles/knightly_theme.dart';
import 'package:material_ui/material_ui.dart';

/// A number of a [StatStrip] and its label ("1512" / "Rapid").
typedef StatStripItem = ({String value, String label});

/// Numbers side by side between an ink rule and a hairline (Minimal Mono): each in the serif over
/// its label, sharing the width.
class const StatStrip({required final List<StatStripItem> stats, super.key})
    extends StatelessWidget {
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
          for (final (:value, :label) in stats)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12.0, bottom: 11.0, right: 6.0),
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
                          fontSize: 22,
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
