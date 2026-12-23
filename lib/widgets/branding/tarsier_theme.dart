/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:zenit_ui/zenit_ui.dart';

/// WCAG 2.x contrast ratio of two opaque colours (1 to 21).
double contrastRatio(Color a, Color b) {
  final double la = a.computeLuminance();
  final double lb = b.computeLuminance();
  final double hi = la > lb ? la : lb;
  final double lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// WCAG AA for normal text; AAA (and high contrast mode) uses 7.
const double minTextContrast = 4.5;
const double highContrastMinimum = 7.0;

// zenit_ui's surfaces, which the accent must stand out from.
const Color _lightSurface = Color(0xFFFFFFFF);
const Color _lightBackground = Color(0xFFFAFAFA);
const Color _darkSurface = Color(0xFF282828);
const Color _darkBackground = Color(0xFF1F1F1F);

/// The tone of [accent] that works as both text and fill on the surfaces of
/// [brightness], with at least [minimum] contrast:
///
/// * light themes: dark enough for accent text on white, and for white
///   text on accent buttons;
/// * dark themes: light enough for accent text on dark grey, and for black
///   text on accent buttons (zenit picks black above luminance 0.4).
///
/// The hue is kept; only the lightness moves, as little as needed.
Color accessibleAccent(Color accent, Brightness brightness, {double minimum = minTextContrast}) {
  final bool dark = brightness == Brightness.dark;
  bool ok(Color c) {
    if (dark) {
      return c.computeLuminance() > 0.4 &&
          contrastRatio(c, _darkSurface) >= minimum &&
          contrastRatio(c, _darkBackground) >= minimum &&
          contrastRatio(c, Colors.black) >= minimum;
    }
    return c.computeLuminance() <= 0.4 &&
        contrastRatio(c, _lightSurface) >= minimum &&
        contrastRatio(c, _lightBackground) >= minimum;
  }

  final Color opaque = accent.withValues(alpha: 1);
  if (ok(opaque)) return opaque;
  final HSLColor hsl = HSLColor.fromColor(opaque);
  for (int step = 1; step <= 100; step++) {
    final double l = (hsl.lightness + (dark ? step : -step) / 100).clamp(0.0, 1.0);
    final Color c = hsl.withLightness(l).toColor();
    if (ok(c)) return c;
  }
  return dark ? Colors.white : Colors.black;
}

/// The theme of the shell, the greeter and every bundled app: zenit_ui's
/// theme with the accent tuned for contrast. With [highContrast], the
/// surfaces are pure black or white, outlines are strong and the accent
/// reaches 7:1.
ThemeData tarsierTheme({
  Brightness brightness = Brightness.light,
  Color? accent,
  bool highContrast = false,
}) {
  final bool dark = brightness == Brightness.dark;
  final Color tuned = accessibleAccent(
    accent ?? TarsierColors.green,
    brightness,
    minimum: highContrast ? highContrastMinimum : minTextContrast,
  );
  final ThemeData base = !highContrast
      ? createZenitTheme(brightness: brightness, primaryColor: tuned)
      : createZenitTheme(
          brightness: brightness,
          primaryColor: tuned,
          backgroundColor: dark ? Colors.black : Colors.white,
          surfaceColor: dark ? Colors.black : Colors.white,
          foregroundColor: dark ? Colors.white : Colors.black,
          outlineColor: dark ? Colors.white70 : Colors.black87,
          disabledColor: dark ? const Color(0xFFA0A0A0) : const Color(0xFF595959),
          hoverColor: dark ? const Color(0x33FFFFFF) : const Color(0x22000000),
        );
  final ThemeData fixed = _fixOnAccent(base, tuned);
  return _withTarsierShapes(fixed).copyWith(
    inputDecorationTheme: tarsierInputDecorationTheme(base, highContrast: highContrast),
    // Flutter's default focus highlight (12 % black) is barely visible on
    // list rows and tiles; tint it with the accent and make it stronger.
    focusColor: focusHighlightColor(fixed.colorScheme, highContrast: highContrast),
  );
}

/// The fill drawn over a focused row, tile or other ink surface.
Color focusHighlightColor(ColorScheme scheme, {bool highContrast = false}) =>
    scheme.primary.withValues(alpha: highContrast ? 0.4 : 0.24);

/// Width of the outline drawn around a focused button or tile.
const double focusOutlineWidth = 2;

/// The colour of that outline: the text colour, which stands out against
/// both the accent and the surface.
Color focusOutlineColor(ColorScheme scheme) => scheme.onSurface;

/// Corner radius of windows: labwc's `cornerRadius` in system/labwc/rc.xml.
/// Dialogs use it too, so they look like the windows they open over.
const double windowCornerRadius = 8;

/// Corner radius of buttons, a step below the surfaces that hold them.
const double buttonCornerRadius = 6;

/// Dialogs with window corners, and buttons with small rounded corners
/// instead of Material's pill shape. A focused button gets a 2 px outline,
/// which shows on the accent fill where the focus tint cannot. Every other
/// part of each button style (colours, padding, text) is kept.
ThemeData _withTarsierShapes(ThemeData theme) {
  const WidgetStatePropertyAll<OutlinedBorder> button = WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(buttonCornerRadius))),
  );
  final BorderSide focused = BorderSide(color: focusOutlineColor(theme.colorScheme), width: focusOutlineWidth);
  ButtonStyle shaped(ButtonStyle? style) {
    final ButtonStyle s = style ?? const ButtonStyle();
    final WidgetStateProperty<BorderSide?>? side = s.side;
    return s.copyWith(
      shape: button,
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused) ? focused : side?.resolve(states),
      ),
    );
  }
  return theme.copyWith(
    dialogTheme: theme.dialogTheme.copyWith(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(windowCornerRadius))),
    ),
    // The pickers are dialogs too, but take their shape from their own themes.
    timePickerTheme: theme.timePickerTheme.copyWith(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(windowCornerRadius))),
    ),
    datePickerTheme: theme.datePickerTheme.copyWith(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(windowCornerRadius))),
    ),
    filledButtonTheme: FilledButtonThemeData(style: shaped(theme.filledButtonTheme.style)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: shaped(theme.elevatedButtonTheme.style)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: shaped(theme.outlinedButtonTheme.style)),
    textButtonTheme: TextButtonThemeData(style: shaped(theme.textButtonTheme.style)),
    segmentedButtonTheme: theme.segmentedButtonTheme.copyWith(style: shaped(theme.segmentedButtonTheme.style)),
  );
}

/// Text fields are filled boxes: no underline and no resting border, and the
/// label stays inside the box as a placeholder instead of floating above it.
/// Focus draws a 2 px accent outline around the whole box so that the
/// keyboard focus stays visible. With high contrast, the resting box also
/// gets an outline, because a faint fill alone does not reach 3:1.
InputDecorationThemeData tarsierInputDecorationTheme(ThemeData theme, {bool highContrast = false}) {
  const BorderRadius radius = BorderRadius.all(Radius.circular(8));
  final ColorScheme scheme = theme.colorScheme;
  OutlineInputBorder box(BorderSide side) => OutlineInputBorder(borderRadius: radius, borderSide: side);
  final BorderSide resting = highContrast ? BorderSide(color: scheme.outline) : BorderSide.none;
  return InputDecorationThemeData(
    filled: true,
    fillColor: scheme.onSurface.withValues(alpha: highContrast ? 0.04 : 0.07),
    hoverColor: scheme.onSurface.withValues(alpha: 0.04),
    floatingLabelBehavior: FloatingLabelBehavior.never,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: box(resting),
    enabledBorder: box(resting),
    disabledBorder: box(BorderSide.none),
    focusedBorder: box(BorderSide(color: scheme.primary, width: 2)),
    errorBorder: box(BorderSide(color: scheme.error)),
    focusedErrorBorder: box(BorderSide(color: scheme.error, width: 2)),
    labelStyle: TextStyle(color: scheme.onSurface.withValues(alpha: 0.7)),
    hintStyle: TextStyle(color: scheme.onSurface.withValues(alpha: 0.7)),
  );
}

/// zenit picks the text colour on the accent from the theme's foreground and
/// background, which in dark themes gives light text on a light accent (or
/// dark on dark). Use black or white by the accent's own luminance, as
/// zenit's accentForegroundColor already does.
ThemeData _fixOnAccent(ThemeData theme, Color accent) {
  final Color on = accent.computeLuminance() > 0.4 ? Colors.black : Colors.white;
  return theme.copyWith(
    // zenit's subtitle style has no font family; take the text theme's
    // (Inter), as titles do. Descriptions wrap instead of being cut to one
    // line with an ellipsis (zenit's default), which hid them at large sizes.
    listTileTheme: theme.listTileTheme.copyWith(
      subtitleTextStyle: theme.textTheme.bodyMedium
          ?.merge(theme.listTileTheme.subtitleTextStyle)
          .copyWith(overflow: TextOverflow.clip),
    ),
    // The containers too: copyWith keeps zenit's values for them, and
    // selected chips and segments are drawn with them.
    colorScheme: theme.colorScheme.copyWith(
      onPrimary: on,
      onSecondary: on,
      primaryContainer: accent,
      onPrimaryContainer: on,
      secondaryContainer: accent,
      onSecondaryContainer: on,
    ),
    extensions: [
      for (final ThemeExtension<dynamic> e in theme.extensions.values)
        if (e is ZenitSwitchTheme) e.copyWith(activeThumbColor: on) else e,
    ],
  );
}
