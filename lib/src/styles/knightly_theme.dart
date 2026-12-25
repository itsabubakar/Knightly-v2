import 'package:lichess_mobile/src/model/analysis/analysis_report.dart';
import 'package:material_ui/material_ui.dart';

/// Knightly's "Minimal Mono" palette: paper and ink, hairlines instead of cards, one cobalt accent.
///
/// Spec: `design/knightly-minimal-mono.html`. Each colour has a light and a dark value; the ones
/// that depend on the theme are read from the [ColorScheme] (`primary` is the accent).
abstract final class Mono() {
  // Light mode.
  static const paper = Color(0xFFFAFAF7);
  static const lightRaised = Color(0xFFF2F1EC);
  static const lightRaised2 = Color(0xFFECEBE5);
  static const ink = Color(0xFF141413);
  static const lightMuted = Color(0xFF66655F);
  static const lightFaint = Color(0xFF9E9C95);
  static const lightLine = Color(0xFFE3E2DC);
  static const lightLine2 = Color(0xFFCFCDC6);
  static const cobalt = Color(0xFF2A49D8);
  static const lightAlert = Color(0xFFB3261E);

  // Dark mode.
  static const night = Color(0xFF111110);
  static const darkRaised = Color(0xFF1A1A18);
  static const darkRaised2 = Color(0xFF232320);
  static const darkText = Color(0xFFEDECE6);
  static const darkMuted = Color(0xFFA3A199);
  static const darkFaint = Color(0xFF77756E);
  static const darkLine = Color(0xFF2E2E2A);
  static const darkLine2 = Color(0xFF3C3C37);
  static const cobaltLight = Color(0xFF8197FF);
  static const darkAlert = Color(0xFFFF8A80);

  /// Good things (a good move, a correct answer, a task done): readable in both themes.
  static const good = Color(0xFF2E9A5C);

  /// Bad things (a mistake, a wrong answer): readable in both themes.
  static const bad = Color(0xFFD5453B);

  /// A puzzle missed earlier, back at the end of a review: dark yellow, the colour of an offline
  /// opponent.
  static const retryLight = Color(0xFF9A7B0A);
  static const retryDark = Color(0xFFD9B13B);

  /// The serif of headlines and numbers: Source Serif 4 (bundled).
  static const serif = 'SourceSerif4';

  /// The phone's own sans, to set text back in it inside a serif style.
  static const sans = 'sans-serif';

  /// The monospace of clocks and engine scores: JetBrains Mono (bundled).
  static const mono = 'JetBrainsMono';

  /// Corner radius of buttons, cards and fields: nearly square.
  static const radius = BorderRadius.all(Radius.circular(4.0));
}

/// The colour of a move judgement or category: lichess's in dark mode, darker shades in light
/// mode so that they stay readable on the paper (the spec's judgement colours).
Color judgementColor(MoveCategory category, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return switch (category) {
    MoveCategory.best => dark ? const Color(0xFF5CC98A) : const Color(0xFF1A7A43),
    MoveCategory.excellent => dark ? const Color(0xFF8BC9A3) : const Color(0xFF3B7D5A),
    MoveCategory.good => dark ? const Color(0xFFA9BFA0) : const Color(0xFF5E7A55),
    MoveCategory.inaccuracy => dark ? const Color(0xFF56B4E9) : const Color(0xFF1F6FA8),
    MoveCategory.mistake => dark ? const Color(0xFFE69F00) : const Color(0xFF9A5B00),
    MoveCategory.blunder => dark ? const Color(0xFFDF5353) : const Color(0xFFC0392F),
  };
}

/// The Minimal Mono [ColorScheme] for [brightness]: `primary` is the cobalt accent, the surfaces
/// paper (or night) and its raised steps, `outline` and `outlineVariant` the control line and the
/// hairline.
ColorScheme makeMonoColorScheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final generated = ColorScheme.fromSeed(seedColor: Mono.cobalt, brightness: brightness);
  final text = isDark ? Mono.darkText : Mono.ink;
  final bg = isDark ? Mono.night : Mono.paper;
  return generated.copyWith(
    primary: isDark ? Mono.cobaltLight : Mono.cobalt,
    onPrimary: bg,
    primaryContainer: isDark ? const Color(0xFF232B4D) : const Color(0xFFE3E8FB),
    onPrimaryContainer: isDark ? const Color(0xFFC9D2FF) : const Color(0xFF1C33A0),
    secondary: text,
    onSecondary: bg,
    secondaryContainer: isDark ? Mono.darkRaised2 : Mono.lightRaised2,
    onSecondaryContainer: text,
    tertiary: Mono.good,
    onTertiary: Colors.white,
    error: isDark ? Mono.darkAlert : Mono.lightAlert,
    onError: isDark ? Mono.night : Colors.white,
    surface: bg,
    surfaceDim: isDark ? const Color(0xFF0C0C0B) : Mono.lightRaised2,
    surfaceBright: isDark ? Mono.darkRaised2 : Colors.white,
    surfaceContainerLowest: isDark ? const Color(0xFF0C0C0B) : Colors.white,
    surfaceContainerLow: isDark ? const Color(0xFF161614) : const Color(0xFFF6F5F1),
    surfaceContainer: isDark ? Mono.darkRaised : Mono.lightRaised,
    surfaceContainerHigh: isDark ? Mono.darkRaised2 : Mono.lightRaised2,
    surfaceContainerHighest: isDark ? const Color(0xFF2A2A27) : const Color(0xFFE5E4DD),
    onSurface: text,
    onSurfaceVariant: isDark ? Mono.darkMuted : Mono.lightMuted,
    outline: isDark ? Mono.darkLine2 : Mono.lightLine2,
    outlineVariant: isDark ? Mono.darkLine : Mono.lightLine,
    inverseSurface: text,
    onInverseSurface: bg,
    inversePrimary: isDark ? Mono.cobalt : Mono.cobaltLight,
    surfaceTint: Colors.transparent,
  );
}

/// The serif [TextTheme]: headlines and large titles in the serif, the rest of the interface in
/// the system sans.
TextTheme _monoTextTheme(TextTheme base) {
  TextStyle? serif(TextStyle? style) =>
      style?.copyWith(fontFamily: Mono.serif, fontWeight: FontWeight.w500);
  return base.copyWith(
    displayLarge: serif(base.displayLarge),
    displayMedium: serif(base.displayMedium),
    displaySmall: serif(base.displaySmall),
    headlineLarge: serif(base.headlineLarge),
    headlineMedium: serif(base.headlineMedium),
    headlineSmall: serif(base.headlineSmall),
    titleLarge: serif(base.titleLarge),
  );
}

/// Knightly's component styles on Android: flat, hairline-ruled, nearly square; ink filled
/// buttons, outlined secondary ones, cobalt text ones.
ThemeData applyMonoComponentThemes(ThemeData theme) {
  final scheme = theme.colorScheme;
  final text = scheme.onSurface;
  final hairline = BorderSide(color: scheme.outlineVariant);
  const buttonShape = WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: Mono.radius));
  const buttonText = WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w600, fontSize: 14));
  const buttonSize = WidgetStatePropertyAll(Size(64, 44));
  Color? disabled(Set<WidgetState> states, Color color) =>
      states.contains(WidgetState.disabled) ? text.withValues(alpha: 0.12) : color;
  final textTheme = _monoTextTheme(theme.textTheme);
  return theme.copyWith(
    textTheme: textTheme,
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: Mono.radius, side: hairline),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: buttonText,
        minimumSize: buttonSize,
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStateProperty.resolveWith((states) => disabled(states, text)),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? text.withValues(alpha: 0.38) : scheme.surface,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: buttonText,
        minimumSize: buttonSize,
        foregroundColor: WidgetStatePropertyAll(text),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(color: disabled(states, text)!),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: buttonText,
        foregroundColor: WidgetStatePropertyAll(scheme.primary),
      ),
    ),
    elevatedButtonTheme: const ElevatedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: buttonText,
        minimumSize: buttonSize,
        elevation: WidgetStatePropertyAll(0),
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: Mono.radius)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      elevation: 0,
      backgroundColor: scheme.surface,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? text : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? text : scheme.onSurfaceVariant,
        ),
      ),
    ),
    appBarTheme: theme.appBarTheme.copyWith(
      backgroundColor: scheme.surface,
      foregroundColor: text,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: hairline),
      titleTextStyle: TextStyle(
        fontFamily: Mono.serif,
        fontSize: 22,
        fontWeight: FontWeight.w500,
        color: text,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.surface,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? scheme.primary : scheme.outline,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    // A selected chip is ink filled, its label and checkmark in the background color.
    chipTheme: theme.chipTheme.copyWith(
      backgroundColor: scheme.surface,
      selectedColor: text,
      checkmarkColor: scheme.surface,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.surface : text,
        ),
      ),
      side: WidgetStateBorderSide.resolveWith(
        (states) =>
            BorderSide(color: states.contains(WidgetState.selected) ? text : scheme.outline),
      ),
      shape: const StadiumBorder(),
      elevation: 0,
      pressElevation: 0,
    ),
    // The selected segment is ink filled too, in an ink outline.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: buttonText,
        side: WidgetStatePropertyAll(BorderSide(color: text)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? text : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.surface : text,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? scheme.surface : text,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      elevation: 2,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8.0))),
      titleTextStyle: TextStyle(
        fontFamily: Mono.serif,
        fontSize: 22,
        fontWeight: FontWeight.w500,
        color: text,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      modalBackgroundColor: scheme.surfaceContainer,
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: scheme.outline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12.0)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: text,
      contentTextStyle: TextStyle(color: scheme.surface, fontSize: 14),
      actionTextColor: scheme.inversePrimary,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: Mono.radius),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.outlineVariant,
      borderRadius: const BorderRadius.all(Radius.circular(2.0)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainer,
      elevation: 2,
      shape: const RoundedRectangleBorder(borderRadius: Mono.radius),
    ),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      border: const OutlineInputBorder(borderRadius: Mono.radius),
      enabledBorder: OutlineInputBorder(
        borderRadius: Mono.radius,
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: Mono.radius,
        borderSide: BorderSide(color: text, width: 1.5),
      ),
    ),
  );
}

/// [Mono.retryLight] or [Mono.retryDark], for the theme of [context].
Color retryColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? Mono.retryDark : Mono.retryLight;
