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
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFF6748E9),
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFFCAB9FF) : const Color(0xFF5839CD),
    onPrimary: dark ? const Color(0xFF261659) : Colors.white,
    primaryContainer: dark ? const Color(0xFF3C2D68) : const Color(0xFFECE6FF),
    onPrimaryContainer: dark ? const Color(0xFFF2EBFF) : const Color(0xFF3A2581),
    surface: dark ? const Color(0xFF171421) : const Color(0xFFF7F6FB),
    surfaceContainerLow: dark ? const Color(0xFF211D30) : Colors.white,
    surfaceContainerHighest: dark ? const Color(0xFF302A41) : const Color(0xFFF1EFF8),
    onSurface: dark ? const Color(0xFFF4EFFC) : const Color(0xFF1F1A2E),
    onSurfaceVariant: dark ? const Color(0xFFC1B9D1) : const Color(0xFF625C73),
    outline: dark ? const Color(0xFF948AA8) : const Color(0xFF7B728B),
    outlineVariant: dark ? const Color(0xFF3D354F) : const Color(0xFFE4E0ED),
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
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: colors.primaryContainer,
      elevation: 1,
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
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      elevation: 3,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
