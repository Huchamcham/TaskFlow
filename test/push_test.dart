import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/push/push.dart';

void main() {
  late _FakePhone phone;
  late _FakeServer server;
  late PushController controller;

  setUp(() {
    phone = _FakePhone();
    server = _FakeServer();
    controller = PushController(phone, server);
  });

  test('signing in links this phone to the account', () async {
    await controller.sync(userId: 'alex', enabled: true);
    expect(phone.permissionRequests, 1);
    expect(server.registered, ['phone-1']);

    await controller.sync(userId: 'alex', enabled: true);
    expect(server.registered, ['phone-1'], reason: 'The same account is not registered twice');
  });

  test('switching accounts moves the phone to the new account', () async {
    await controller.sync(userId: 'alex', enabled: true);
    await controller.sync(userId: 'sam', enabled: true);
    expect(server.registered, ['phone-1', 'phone-1']);
    expect(phone.permissionRequests, 1);
  });

  test('signing out stops notifications while the account can still ask', () async {
    await controller.sync(userId: 'alex', enabled: true);
    await controller.beforeSignOut();
    expect(server.unregistered, ['phone-1']);
    await controller.sync(userId: null, enabled: true);
    await controller.beforeSignOut();
    expect(server.unregistered, ['phone-1'], reason: 'Nothing left to remove');
  });

  test('turning notifications off removes the phone, and on adds it back', () async {
    await controller.sync(userId: 'alex', enabled: true);
    await controller.sync(userId: 'alex', enabled: false);
    expect(server.unregistered, ['phone-1']);
    await controller.sync(userId: 'alex', enabled: true);
    expect(server.registered, ['phone-1', 'phone-1']);
  });

  test('a phone with notifications off is never registered', () async {
    await controller.sync(userId: 'alex', enabled: false);
    expect(server.registered, isEmpty);
    expect(phone.permissionRequests, 0);
  });

  test('demo mode has no server, so nothing happens', () async {
    final demo = PushController(phone, null);
    await demo.sync(userId: 'alex', enabled: true);
    await demo.beforeSignOut();
    expect(phone.permissionRequests, 0);
  });

  test('a notification opens its task', () {
    const message = PushMessage(title: 't', data: {'project': 'launch', 'task': 'announce'});
    expect(message.location, '/projects/launch/tasks/announce');
    expect(const PushMessage(title: 't').location, isNull);
  });
}

class _FakePhone implements PushPlatform {
  var permissionRequests = 0;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<String?> token() async => 'phone-1';
  @override
  Stream<String> get tokenRefresh => const Stream.empty();
  @override
  Stream<PushMessage> get foreground => const Stream.empty();
  @override
  Stream<PushMessage> get opened => const Stream.empty();
  @override
  Future<PushMessage?> initial() async => null;
}

class _FakeServer implements PushBackend {
  final registered = <String>[];
  final unregistered = <String>[];

  @override
  Future<void> register(String token) async => registered.add(token);
  @override
  Future<void> unregister(String token) async => unregistered.add(token);
}
