import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/device_preferences.dart';
import '../auth/auth_repository.dart';

const pushPreferenceKey = 'taskflow.push.v1';

/// A push notification the app received or the person tapped.
class PushMessage {
  const PushMessage({this.title, this.body, this.data = const {}});

  final String? title;
  final String? body;
  final Map<String, String> data;

  /// The task this notification is about.
  String? get location {
    final project = data['project'], task = data['task'];
    if (project == null || task == null || project.isEmpty || task.isEmpty) return null;
    return '/projects/${Uri.encodeComponent(project)}/tasks/${Uri.encodeComponent(task)}';
  }
}

/// The phone's push service (Firebase on Android). Tests and demo builds use [NoPush].
abstract interface class PushPlatform {
  Future<bool> requestPermission();
  Future<String?> token();
  Stream<String> get tokenRefresh;
  Stream<PushMessage> get foreground;
  Stream<PushMessage> get opened;
  Future<PushMessage?> initial();
}

class NoPush implements PushPlatform {
  const NoPush();

  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get tokenRefresh => const Stream.empty();
  @override
  Stream<PushMessage> get foreground => const Stream.empty();
  @override
  Stream<PushMessage> get opened => const Stream.empty();
  @override
  Future<PushMessage?> initial() async => null;
}

/// Where the app registers this phone and asks the server to send queued notifications.
abstract interface class PushBackend {
  Future<void> register(String token);
  Future<void> unregister(String token);
}

class SupabasePushBackend implements PushBackend {
  const SupabasePushBackend(this._client);

  final SupabaseClient _client;

  @override
  Future<void> register(String token) => _client.rpc('tf_register_push_token', params: {
    'p_token': token,
    'p_platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
  });

  @override
  Future<void> unregister(String token) =>
      _client.rpc('tf_unregister_push_token', params: {'p_token': token});
}

final pushPlatformProvider = Provider<PushPlatform>((ref) => const NoPush());

final pushBackendProvider = Provider<PushBackend?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : SupabasePushBackend(client);
});

final pushEnabledProvider = AsyncNotifierProvider<PushEnabledController, bool>(PushEnabledController.new);

class PushEnabledController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      return await ref.watch(preferencesProvider).read(pushPreferenceKey) != 'off';
    } catch (_) {
      return true;
    }
  }

  Future<void> select(bool enabled) async {
    state = AsyncData(enabled);
    await ref.read(preferencesProvider).write(pushPreferenceKey, enabled ? 'on' : 'off');
  }
}

/// Links this phone to the active account, so its notifications arrive here.
final pushControllerProvider = Provider<PushController>((ref) {
  final controller = PushController(ref.watch(pushPlatformProvider), ref.watch(pushBackendProvider));
  void update() => unawaited(controller.sync(
    userId: ref.read(sessionProvider).value?.id,
    enabled: ref.read(pushEnabledProvider).value,
  ));
  ref.listen(sessionProvider.select((session) => session.value?.id), (_, _) => update());
  ref.listen(pushEnabledProvider, (_, _) => update());
  final refreshed = controller.platform.tokenRefresh.listen((_) {
    controller.forget();
    update();
  });
  ref.onDispose(refreshed.cancel);
  update();
  return controller;
});

class PushController {
  PushController(this.platform, this._backend);

  final PushPlatform platform;
  final PushBackend? _backend;
  String? _token;
  String? _registeredFor;
  var _askedPermission = false;
  var _work = Future<void>.value();

  /// Forgets the registration so the next sync registers the new token.
  void forget() => _registeredFor = null;

  /// Registers the phone for [userId], or removes it when notifications are off.
  Future<void> sync({required String? userId, required bool? enabled}) =>
      _work = _work.then((_) => _sync(userId, enabled)).catchError((Object _) {});

  Future<void> _sync(String? userId, bool? enabled) async {
    final backend = _backend;
    if (backend == null || enabled == null) return;
    if (userId == null) {
      // Signed out. The phone was unregistered before the session ended.
      _registeredFor = null;
      return;
    }
    if (!enabled) {
      final token = _token ?? await platform.token();
      if (token != null && _registeredFor != null) await backend.unregister(token);
      _registeredFor = null;
      return;
    }
    if (_registeredFor == userId) return;
    if (!_askedPermission) {
      _askedPermission = true;
      await platform.requestPermission();
    }
    final token = await platform.token();
    if (token == null) return;
    _token = token;
    // Registering moves the phone from the previous account to this one.
    await backend.register(token);
    _registeredFor = userId;
  }

  /// Runs while the account is still signed in, so it stops getting notifications here.
  Future<void> beforeSignOut() async {
    await _work;
    final token = _token, backend = _backend;
    if (token == null || backend == null || _registeredFor == null) return;
    try {
      await backend.unregister(token);
    } catch (_) {
      // The server drops phones Firebase no longer knows about.
    }
    _registeredFor = null;
  }
}
