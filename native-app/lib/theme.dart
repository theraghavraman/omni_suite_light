import 'package:material_ui/material_ui.dart';

/// Colors and type taken from the Omni Suite web app (omni-ui-revamp-color.css),
/// so the native app keeps the same look.
class OmniColors {
  static const canvas = Color(0xFFF2F5F6);
  static const surface = Color(0xFFFFFFFF);
  static const inset = Color(0xFFF6F8F9);
  static const line = Color(0xFFE0E6EA);
  static const lineStrong = Color(0xFFC9D2D9);
  static const ink = Color(0xFF0F1D2B);
  static const ink2 = Color(0xFF3A4957);
  static const muted = Color(0xFF687685);
  static const accent = Color(0xFF0B7A82);
  static const accentHover = Color(0xFF08646B);
  static const accentSoft = Color(0xFFE2F3F2);
  static const mint = Color(0xFFA1FFEA);
  static const signal = Color(0xFFF0651A);
  static const ok = Color(0xFF1C7F52);
  static const okSoft = Color(0xFFE3F3EA);
  static const warn = Color(0xFF9A6400);
  static const warnSoft = Color(0xFFFBF1DC);
  static const danger = Color(0xFFB42318);
  static const dangerSoft = Color(0xFFFDECEA);
}

const displayFont = 'BricolageGrotesque';
const bodyFont = 'Figtree';
const monoFont = 'FiraCode';

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: OmniColors.accent,
    primary: OmniColors.accent,
    surface: OmniColors.surface,
    onSurface: OmniColors.ink,
    error: OmniColors.danger,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: bodyFont);
  final text = base.textTheme.apply(bodyColor: OmniColors.ink, displayColor: OmniColors.ink);
  return base.copyWith(
    scaffoldBackgroundColor: OmniColors.canvas,
    textTheme: text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(fontFamily: displayFont, fontWeight: FontWeight.w800, letterSpacing: -0.5),
      headlineMedium: text.headlineMedium?.copyWith(fontFamily: displayFont, fontWeight: FontWeight.w800, letterSpacing: -0.4),
      headlineSmall: text.headlineSmall?.copyWith(fontFamily: displayFont, fontWeight: FontWeight.w800),
      titleLarge: text.titleLarge?.copyWith(fontFamily: displayFont, fontWeight: FontWeight.w600),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: OmniColors.canvas,
      foregroundColor: OmniColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: displayFont, fontWeight: FontWeight.w800, fontSize: 20, color: OmniColors.ink),
    ),
    cardTheme: CardThemeData(
      color: OmniColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: OmniColors.line)),
    ),
    dividerTheme: const DividerThemeData(color: OmniColors.line, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: OmniColors.accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: OmniColors.ink,
        side: const BorderSide(color: OmniColors.lineStrong),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: OmniColors.inset,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: OmniColors.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: OmniColors.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: OmniColors.accent, width: 1.6)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: OmniColors.inset,
      selectedColor: OmniColors.accentSoft,
      side: const BorderSide(color: OmniColors.line),
      labelStyle: const TextStyle(fontFamily: bodyFont, fontWeight: FontWeight.w500, color: OmniColors.ink),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
