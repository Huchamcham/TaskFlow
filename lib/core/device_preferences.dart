import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class DevicePreferences {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class LocalPreferences implements DevicePreferences {
  LocalPreferences() : _preferences = SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read(String key) => _preferences.getString(key);

  @override
  Future<void> write(String key, String value) =>
      _preferences.setString(key, value);
}

final preferencesProvider = Provider<DevicePreferences>(
  (ref) => LocalPreferences(),
);
