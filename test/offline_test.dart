import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/workspace_provider.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/offline_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/auth/auth_repository.dart';

import 'support/memory_preferences.dart';

void main() {
  late _FakeServer server;
  late MemoryPreferences phone;
  late OfflineWorkspaceRepository repository;

  setUp(() async {
    server = _FakeServer(DemoWorkspaceRepository(MemoryPreferences()));
    phone = MemoryPreferences();
    repository = OfflineWorkspaceRepository(server, phone, demoUserId);
    await repository.fetch();
  });

  Future<void> reconnect() async {
    server.online = true;
    repository.retryNow();
    await repository.fetch();
  }

  Json addTask(String title, {String section = 'launch-0'}) => {
    'p_project_id': 'launch', 'p_title': title, 'p_section_id': section, 'p_parent_id': null,
  };

  test('the saved copy is shown when the server cannot be reached', () async {
    server.online = false;
    final workspace = await repository.fetch();
    expect(workspace.project('launch'), isNotNull);
    expect(repository.status.value.offline, isTrue);
  });

  test('changes made offline are queued and sent in order, with new ids swapped in', () async {
    server.online = false;
    final localId = await repository.mutate(Operation.addTask, addTask('Plan the webinar'));
    expect(localId, startsWith('local-'));
    await repository.mutate(Operation.updateTask, {'p_id': localId, 'p_patch': {'title': 'Plan the launch webinar'}});
    expect(repository.status.value.pending, 2);
    final offline = await repository.fetch();
    expect(offline.task(localId!)?.title, 'Plan the launch webinar', reason: 'Offline changes show right away');

    await reconnect();
    final online = await repository.fetch();
    final created = online.tasks.where((task) => task.title == 'Plan the launch webinar').single;
    expect(created.id, isNot(localId), reason: 'The server created it with its own id');
    expect(repository.status.value.pending, 0);
    expect(repository.status.value.synced, 2);
    expect(repository.status.value.offline, isFalse);
  });

  test('changes the server refuses are reported, and the rest still sync', () async {
    server.online = false;
    await repository.mutate(Operation.updateTask, {'p_id': 'schedule', 'p_patch': {'title': 'Renamed offline'}});
    await repository.mutate(Operation.addComment, {'p_id': 'announce', 'p_body': 'Written on the train'});
    // Meanwhile someone deletes the first task on the server.
    await server.inner.mutate(Operation.deleteTask, {'p_id': 'schedule'});

    await reconnect();
    expect(repository.status.value.failed, hasLength(1));
    expect(repository.status.value.failed.single, startsWith('Changing a task'));
    expect(repository.status.value.synced, 1);
    final workspace = await repository.fetch();
    expect(workspace.comments.any((comment) => comment.body == 'Written on the train'), isTrue);

    repository.acknowledge();
    expect(repository.status.value.failed, isEmpty);
  });

  test('changes that need the server say so while offline', () async {
    server.online = false;
    await expectLater(
      repository.mutate(Operation.joinCompany, {'p_code': 'ABC'}),
      throwsA(isA<OfflineException>()),
    );
    expect(repository.status.value.pending, 0);
  });

  test('the queue survives the app restarting', () async {
    server.online = false;
    await repository.mutate(Operation.addComment, {'p_id': 'announce', 'p_body': 'Saved for later'});
    final restarted = OfflineWorkspaceRepository(server, phone, demoUserId);
    await Future<void>.delayed(Duration.zero);
    expect(restarted.status.value.pending, 1);
    server.online = true;
    final workspace = await restarted.fetch();
    expect(workspace.comments.any((comment) => comment.body == 'Saved for later'), isTrue);
  });

  testWidgets('the app says when it is offline and how many changes are waiting', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(phone),
        initialThemeProvider.overrideWithValue(ThemeMode.light),
        workspaceRepositoryProvider.overrideWithValue(repository),
      ],
      child: const TaskFlowApp(),
    ));
    // The saved copy loads through real storage calls, so let real time pass.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining("You're offline"), findsNothing);

    server.online = false;
    await tester.runAsync(() => repository.mutate(Operation.addComment, {'p_id': 'announce', 'p_body': 'Offline note'}));
    await tester.pumpAndSettle();
    expect(find.text("You're offline. 1 change waiting to sync."), findsOneWidget);

    server.online = true;
    await tester.tap(find.text('Retry'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining("You're offline"), findsNothing);
    expect(find.text('Back online. 1 change synced.'), findsOneWidget);
    // Stop the automatic retry timer before the test ends.
    await tester.pumpWidget(const SizedBox());
  });

  test('without a saved copy, being offline is an error', () async {
    server.online = false;
    final fresh = OfflineWorkspaceRepository(server, MemoryPreferences(), demoUserId);
    await expectLater(fresh.fetch(), throwsA(isA<OfflineException>()));
  });
}

class _FakeServer implements RemoteWorkspaceRepository {
  _FakeServer(this.inner);

  final DemoWorkspaceRepository inner;
  var online = true;

  void _check() {
    if (!online) throw const OfflineException();
  }

  @override
  Future<Json> fetchSnapshot() async {
    _check();
    return inner.snapshot();
  }

  @override
  Future<Workspace> fetch() async => Workspace.fromJson(await fetchSnapshot());

  @override
  Future<String?> mutate(Operation operation, Json parameters) async {
    _check();
    return inner.mutate(operation, parameters);
  }

  @override
  Stream<void> changes(String userId) => const Stream.empty();
  @override
  Future<List<ActivityEntry>> activity(String taskId) async => const [];
  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) async => path;
  @override
  Future<Uri> fileLink(String path) async => Uri.parse('https://example.com/$path');
  @override
  Future<void> removeStoredFile(String path) async {}
  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) async => 'https://example.com/a.png';
  @override
  Future<void> removeAvatar(String url) async {}
  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) async => {};
}
