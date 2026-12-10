import 'package:firebase_messaging/firebase_messaging.dart';

import 'push.dart';

/// Push notifications through Firebase Cloud Messaging.
///
/// This uses registration tokens. Firebase is moving to installation IDs (register() and
/// onRegistered), but tokens remain fully supported with no end date, and the server
/// sends to them with the documented HTTP v1 `token` field.
// ignore_for_file: deprecated_member_use
class FirebasePush implements PushPlatform {
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  static PushMessage _convert(RemoteMessage message) => PushMessage(
    title: message.notification?.title,
    body: message.notification?.body,
    data: {
      for (final MapEntry(:key, :value) in message.data.entries)
        if (value != null) key: value.toString(),
    },
  );

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> token() => _messaging.getToken();

  @override
  Stream<String> get tokenRefresh => _messaging.onTokenRefresh;

  @override
  Stream<PushMessage> get foreground => FirebaseMessaging.onMessage.map(_convert);

  @override
  Stream<PushMessage> get opened => FirebaseMessaging.onMessageOpenedApp.map(_convert);

  @override
  Future<PushMessage?> initial() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : _convert(message);
  }
}
