import 'package:material_ui/material_ui.dart';

/// The four looks: dark or light, each with a high contrast variant
class Palette extends ThemeExtension<Palette> {
  final Color background, surface, field, line, text, quiet, accent, onAccent, mark, good, bad;

  /// [mark] shows what is selected: the accent, or a darker one where that would be too faint
  /// Lines are thicker in high contrast, where they do the work of the shades
  final double stroke;

  const Palette({
    required this.background,
    required this.surface,
    required this.field,
    required this.line,
    required this.text,
    required this.quiet,
    required this.accent,
    required this.onAccent,
    required this.mark,
    required this.good,
    required this.bad,
    this.stroke = 1,
  });

  bool get highContrast => stroke > 1;

  static const dark = Palette(
      background: Color(0xFF06141B), surface: Color(0xFF0D222C), field: Color(0xFF15303C), line: Color(0xFF27495A),
      text: Color(0xFFEFF7F8), quiet: Color(0xFF9DB7C1), accent: Color(0xFFFFB92E), onAccent: Color(0xFF1C1300),
      mark: Color(0xFFFFB92E), good: Color(0xFF5BD6A2), bad: Color(0xFFFF8A7A));

  static const light = Palette(
      background: Color(0xFFE6EFF1), surface: Color(0xFFFFFFFF), field: Color(0xFFF1F6F7), line: Color(0xFFB9CDD3),
      text: Color(0xFF0A2029), quiet: Color(0xFF47616C), accent: Color(0xFFFFB92E), onAccent: Color(0xFF1C1300),
      mark: Color(0xFF8F5B00), good: Color(0xFF0B6B49), bad: Color(0xFFB3261E));

  static const darkContrast = Palette(
      background: Color(0xFF000000), surface: Color(0xFF000000), field: Color(0xFF000000), line: Color(0xFFFFFFFF),
      text: Color(0xFFFFFFFF), quiet: Color(0xFFFFFFFF), accent: Color(0xFFFFE600), onAccent: Color(0xFF000000),
      mark: Color(0xFFFFE600), good: Color(0xFF6BFFB8), bad: Color(0xFFFFA79B), stroke: 2);

  static const lightContrast = Palette(
      background: Color(0xFFFFFFFF), surface: Color(0xFFFFFFFF), field: Color(0xFFFFFFFF), line: Color(0xFF000000),
      text: Color(0xFF000000), quiet: Color(0xFF000000), accent: Color(0xFF002B9E), onAccent: Color(0xFFFFFFFF),
      mark: Color(0xFF002B9E), good: Color(0xFF00452C), bad: Color(0xFF8C0009), stroke: 2);

  static Palette pick({required bool light, required bool contrast}) =>
      light ? (contrast ? lightContrast : Palette.light) : (contrast ? darkContrast : dark);

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => other == null || t < 0.5 ? this : other;
}

extension PaletteOf on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
}

ThemeData buildTheme({required bool light, required bool contrast, bool wingdings = false}) {
  // Wingdings isn't free to pass on. This one has the same symbols, drawn by the Noto project.
  final font = wingdings ? "FISH Dings" : "Chakra Petch";
  final p = Palette.pick(light: light, contrast: contrast);
  final line = BorderSide(color: p.line, width: p.stroke);
  final focus = BorderSide(color: contrast ? p.accent : p.text, width: contrast ? 4 : 2);
  final shape = WidgetStateProperty.resolveWith<OutlinedBorder>((states) => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
      side: states.contains(WidgetState.focused) ? focus : BorderSide.none));
  const padding = WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18, vertical: 16));
  final label = WidgetStatePropertyAll(TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600));
  OutlineInputBorder border(BorderSide side) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: side);

  return ThemeData(
    brightness: light ? Brightness.light : Brightness.dark,
    fontFamily: font,
    scaffoldBackgroundColor: p.background,
    extensions: [p],
    colorScheme: ColorScheme(
        brightness: light ? Brightness.light : Brightness.dark,
        primary: p.accent, onPrimary: p.onAccent, secondary: p.accent, onSecondary: p.onAccent,
        error: p.bad, onError: p.background, surface: p.surface, onSurface: p.text,
        onSurfaceVariant: p.quiet, outline: p.line),
    textTheme: TextTheme(
        headlineLarge: TextStyle(fontSize: 38, height: 1, fontWeight: FontWeight.w700, color: p.text),
        titleLarge: TextStyle(fontSize: 24, height: 1.1, fontWeight: FontWeight.w600, color: p.text),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
        bodyLarge: TextStyle(fontSize: 16, color: p.text),
        bodyMedium: TextStyle(fontSize: 15, height: 1.4, color: p.text),
        bodySmall: TextStyle(fontSize: 14, height: 1.4, color: p.quiet)),
    dividerTheme: DividerThemeData(color: p.line, thickness: p.stroke, space: p.stroke),
    filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(shape: shape, padding: padding, textStyle: label)),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
            padding: padding, textStyle: label,
            foregroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.disabled) ? p.quiet : p.text),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
            side: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? focus : line))),
    textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(shape: shape, textStyle: label, foregroundColor: WidgetStatePropertyAll(p.text))),
    inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: p.field, isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        hintStyle: TextStyle(color: p.quiet),
        enabledBorder: border(line), focusedBorder: border(focus), border: border(line)),
    switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStatePropertyAll(contrast ? p.line : p.quiet),
        thumbColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? p.onAccent : p.quiet),
        trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? p.accent : p.field)),
    dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: line)),
    popupMenuTheme: PopupMenuThemeData(
        color: p.surface, textStyle: TextStyle(fontFamily: font, fontSize: 15, color: p.text),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: line)),
    menuTheme: MenuThemeData(
        style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(p.surface),
            side: WidgetStatePropertyAll(line),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))))),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
  );
}
