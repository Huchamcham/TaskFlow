import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_provider.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/auth/auth_repository.dart';

import 'support/memory_preferences.dart';

void main() {
  test('creating a project creates an owner and three ordered sections', () async {
    final preferences = MemoryPreferences();
    final repo = DemoWorkspaceRepository(preferences);
    final id = (await repo.mutate(Operation.createProject, {
      'p_name': 'Release', 'p_description': 'Launch plan',
    }))!;
    final reloaded = await DemoWorkspaceRepository(preferences).fetch();
    expect(reloaded.project(id)?.name, 'Release');
    expect(reloaded.projectMembers(id).single.isOwner, isTrue);
    expect(reloaded.projectSections(id).map((section) => section.name), ['To Do', 'In Progress', 'Done']);
  });

  test('task moves keep status and section deletion preserves the cards', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.moveTask, {
      'p_id': 'announce', 'p_section_id': 'launch-1', 'p_before_id': 'visuals',
    });
    var workspace = await repo.fetch();
    expect(workspace.sectionTasks('launch-1').map((task) => task.id), ['announce', 'visuals']);
    expect(workspace.task('announce')?.status, TaskStatus.todo);
    await repo.mutate(Operation.deleteSection, {'p_id': 'launch-1'});
    workspace = await repo.fetch();
    expect(workspace.sectionTasks('launch-0').map((task) => task.id), ['schedule', 'announce', 'visuals']);
  });

  test('task completion records a time and reopening clears it', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.updateTask, {'p_id': 'announce', 'p_patch': {'status': 'done'}});
    final completed = (await repo.fetch()).task('announce')!;
    expect(completed.completedAt, isNotNull);
    expect(completed.isDone, isTrue);
    await repo.mutate(Operation.updateTask, {'p_id': 'announce', 'p_patch': {'status': 'todo'}});
    expect((await repo.fetch()).task('announce')?.completedAt, isNull);
  });

  test('removing a member clears only their assignments in that project', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.removeMember, {'p_project_id': 'launch', 'p_user_id': 'demo-jules'});
    final workspace = await repo.fetch();
    expect(workspace.task('visuals')?.assigneeId, isNull);
    expect(workspace.task('assets')?.assigneeId, 'demo-jules');
  });

  test('a rejected board move restores its previous position', () async {
    final preferences = MemoryPreferences();
    final repository = _RejectingMove(DemoWorkspaceRepository(preferences));
    final container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(preferences),
      workspaceRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final sessionListener = container.listen(sessionProvider, (_, _) {});
    addTearDown(sessionListener.close);
    await container.read(sessionProvider.future);
    final workspaceListener = container.listen(workspaceProvider, (_, _) {});
    addTearDown(workspaceListener.close);
    await container.read(workspaceProvider.future);
    final actions = container.read(workspaceProvider.notifier);
    final rejected = expectLater(actions.moveTask('announce', 'launch-1'), throwsA(isA<WorkspaceException>()));
    await repository.started.future;
    expect(container.read(workspaceProvider).value?.task('announce')?.sectionId, 'launch-1');
    repository.result.completeError(const WorkspaceException('Move rejected.'));
    await rejected;
    expect(container.read(workspaceProvider).value?.task('announce')?.sectionId, 'launch-0');
  });
}

class _RejectingMove implements WorkspaceRepository {
  _RejectingMove(this._inner);

  final WorkspaceRepository _inner;
  final started = Completer<void>();
  final result = Completer<String?>();

  @override
  Stream<void> changes(String userId) => const Stream.empty();

  @override
  Future<Workspace> fetch() => _inner.fetch();

  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) => _inner.storeAvatar(bytes, mimeType);

  @override
  Future<void> removeAvatar(String url) => _inner.removeAvatar(url);

  @override
  Future<List<ActivityEntry>> activity(String taskId) => _inner.activity(taskId);

  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) => _inner.storeFile(path, bytes, mimeType);

  @override
  Future<Uri> fileLink(String path) => _inner.fileLink(path);

  @override
  Future<void> removeStoredFile(String path) => _inner.removeStoredFile(path);

  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) =>
      _inner.askAssistant(request, onText: onText);

  @override
  Future<String?> mutate(Operation operation, Json parameters) {
    if (operation != Operation.moveTask) return _inner.mutate(operation, parameters);
    started.complete();
    return result.future;
  }
}
