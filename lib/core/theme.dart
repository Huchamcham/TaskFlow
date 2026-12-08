import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'device_preferences.dart';

const themePreferenceKey = 'taskflow.theme';
final initialThemeProvider = Provider<ThemeMode>((ref) => ThemeMode.system);
final themeModeProvider = NotifierProvider<ThemeController, ThemeMode>(ThemeController.new);

ThemeMode themeModeFromKey(String? key) => ThemeMode.values.firstWhere(
  (mode) => mode.name == key,
  orElse: () => ThemeMode.system,
);

class ThemeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ref.watch(initialThemeProvider);

  Future<void> select(ThemeMode mode) async {
    final previous = state;
    if (mode == previous) return;
    state = mode;
    try {
      await ref.read(preferencesProvider).write(themePreferenceKey, mode.name);
    } catch (_) {
      if (state == mode) state = previous;
      rethrow;
    }
  }
}

ThemeData taskFlowTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  // Honey and amber yellows. Text on yellow is always dark, and yellow text on light
  // backgrounds uses a deep amber so it stays readable.
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFFF2B600),
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFFFFD15C) : const Color(0xFF7D5700),
    onPrimary: dark ? const Color(0xFF3F2E00) : Colors.white,
    primaryContainer: dark ? const Color(0xFF5A4300) : const Color(0xFFFFE59A),
    onPrimaryContainer: dark ? const Color(0xFFFFE9A8) : const Color(0xFF3D2A00),
    secondaryContainer: dark ? const Color(0xFF4D3F1A) : const Color(0xFFFFF0C2),
    onSecondaryContainer: dark ? const Color(0xFFFCE7B0) : const Color(0xFF3A2C05),
    tertiaryContainer: dark ? const Color(0xFF5C4A12) : const Color(0xFFFFF4CF),
    onTertiaryContainer: dark ? const Color(0xFFFFE7A0) : const Color(0xFF3B2E00),
    surface: dark ? const Color(0xFF17150F) : const Color(0xFFFBF8F1),
    surfaceContainerLow: dark ? const Color(0xFF211E16) : Colors.white,
    surfaceContainerHigh: dark ? const Color(0xFF2A261C) : const Color(0xFFF6F1E4),
    surfaceContainerHighest: dark ? const Color(0xFF332E22) : const Color(0xFFF3EEDF),
    onSurface: dark ? const Color(0xFFF2EDE1) : const Color(0xFF1F1B13),
    onSurfaceVariant: dark ? const Color(0xFFCFC6B1) : const Color(0xFF645D4C),
    outline: dark ? const Color(0xFF9A907A) : const Color(0xFF807660),
    outlineVariant: dark ? const Color(0xFF3F392C) : const Color(0xFFE8E1CF),
  );
  final base = ThemeData(useMaterial3: true, colorScheme: colors);
  final type = base.textTheme;
  return base.copyWith(
    scaffoldBackgroundColor: colors.surface,
    textTheme: type.copyWith(
      headlineLarge: type.headlineLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1.2),
      headlineMedium: type.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8),
      titleLarge: type.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleMedium: type.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      labelLarge: type.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    // No pill behind the selected tab: its icon and label glow yellow instead.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: 1,
      iconTheme: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
          ? IconThemeData(color: _navGlowInk(dark), size: 27, shadows: _navGlow(dark))
          : IconThemeData(color: colors.onSurfaceVariant, size: 24)),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected)
          ? type.labelMedium?.copyWith(color: _navGlowInk(dark), fontWeight: FontWeight.w800, shadows: _navGlow(dark))
          : type.labelMedium?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w600)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    )),
    // A bright yellow action button with dark text in both themes.
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: const Color(0xFFFFC928),
      foregroundColor: const Color(0xFF2B1F00),
      elevation: 3,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// The selected tab's colour: bright honey on dark, deep amber on light so it stays readable.
Color _navGlowInk(bool dark) => dark ? const Color(0xFFFFD54F) : const Color(0xFF8A6100);

/// A soft yellow halo around the selected tab's icon and label.
List<Shadow> _navGlow(bool dark) => [
  Shadow(color: const Color(0xFFFFC928).withValues(alpha: dark ? 0.85 : 0.7), blurRadius: 14),
  Shadow(color: const Color(0xFFFFC928).withValues(alpha: dark ? 0.45 : 0.35), blurRadius: 28),
];
