import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/device_preferences.dart';
import 'core/theme.dart';
import 'features/auth/auth_repository.dart';
import 'features/push/firebase_push.dart';
import 'features/push/push.dart';
import 'features/reminders/local_reminders.dart';
import 'features/reminders/reminders.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: String.fromEnvironment('SUPABASE_ANON_KEY'),
  );
  final preferences = LocalPreferences();
  final theme = await _loadTheme(preferences);
  try {
    SupabaseClient? client;
    if (url.isNotEmpty || key.isNotEmpty) {
      final endpoint = Uri.tryParse(url);
      if (endpoint == null || !endpoint.hasAuthority ||
          !{'http', 'https'}.contains(endpoint.scheme) || key.isEmpty) {
        throw const FormatException('Supply the Supabase URL and publishable key together.');
      }
      if (!_isClientKey(key)) {
        throw const FormatException('Use a Supabase publishable key for the mobile app.');
      }
      final supabase = await Supabase.initialize(url: url, publishableKey: key);
      client = supabase.client;
    }
    // Push needs the server, so demo mode skips it. Without android/app/google-services.json
    // Firebase cannot start, and the app runs without push.
    PushPlatform push = const NoPush();
    if (client != null) {
      try {
        await Firebase.initializeApp();
        push = FirebasePush();
      } catch (_) {}
    }
    runApp(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        initialThemeProvider.overrideWithValue(theme),
        supabaseProvider.overrideWithValue(client),
        reminderPlatformProvider.overrideWithValue(LocalReminders()),
        pushPlatformProvider.overrideWithValue(push),
      ],
      child: const TaskFlowApp(),
    ));
  } catch (_) {
    runApp(MaterialApp(
      title: 'TaskFlow',
      theme: taskFlowTheme(Brightness.light),
      darkTheme: taskFlowTheme(Brightness.dark),
      themeMode: theme,
      home: Scaffold(
        body: Center(child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Could not start TaskFlow'),
              const SizedBox(height: 8),
              const Text('Check the Supabase URL and publishable key, or restart the app in demo mode.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: main, child: const Text('Retry')),
            ],
          ),
        )),
      ),
    ));
  }
}

bool _isClientKey(String key) {
  if (key.startsWith('sb_publishable_')) return true;
  final parts = key.split('.');
  if (parts.length != 3) return false;
  try {
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    return payload is Map<String, dynamic> && payload['role'] == 'anon';
  } on FormatException {
    return false;
  }
}

Future<ThemeMode> _loadTheme(DevicePreferences preferences) async {
  try {
    return themeModeFromKey(await preferences.read(themePreferenceKey));
  } catch (_) {
    return ThemeMode.system;
  }
}
