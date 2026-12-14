import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_repository.dart';
import '../device_preferences.dart';
import 'demo_workspace_repository.dart';
import 'offline_workspace_repository.dart';
import 'supabase_workspace_repository.dart';
import 'workspace.dart';
import 'workspace_repository.dart';

final workspaceRepositoryProvider = Provider<WorkspaceRepository>((ref) {
  final client = ref.watch(supabaseProvider);
  if (client == null) return DemoWorkspaceRepository(ref.watch(preferencesProvider));
  final remote = SupabaseWorkspaceRepository(client);
  final userId = ref.watch(sessionProvider.select((session) => session.value?.id));
  if (userId == null) return remote;
  return OfflineWorkspaceRepository(remote, ref.watch(preferencesProvider), userId);
});

/// Whether the app is showing a saved copy, and what is waiting to sync.
final syncStatusProvider = NotifierProvider<SyncStatusController, SyncStatus>(SyncStatusController.new);

class SyncStatusController extends Notifier<SyncStatus> {
  Timer? _retry;

  @override
  SyncStatus build() {
    final repository = ref.watch(workspaceRepositoryProvider);
    ref.onDispose(() => _retry?.cancel());
    if (repository is! OfflineWorkspaceRepository) return const SyncStatus();
    void update() {
      state = repository.status.value;
      _scheduleRetry();
    }
    repository.status.addListener(update);
    ref.onDispose(() => repository.status.removeListener(update));
    return repository.status.value;
  }

  /// While offline or with changes waiting, try the server again every 20 seconds.
  void _scheduleRetry() {
    final waiting = state.offline || state.pending > 0;
    if (!waiting) {
      _retry?.cancel();
      _retry = null;
    } else {
      _retry ??= Timer.periodic(const Duration(seconds: 20), (_) {
        unawaited(ref.read(workspaceProvider.notifier).refresh());
      });
    }
  }

  /// Tries the server now instead of waiting for the next automatic retry.
  Future<void> retry() {
    final repository = ref.read(workspaceRepositoryProvider);
    if (repository is OfflineWorkspaceRepository) repository.retryNow();
    return ref.read(workspaceProvider.notifier).refresh();
  }

  /// Marks the one-time sync report as shown.
  void acknowledge() {
    final repository = ref.read(workspaceRepositoryProvider);
    if (repository is OfflineWorkspaceRepository) repository.acknowledge();
  }
}

/// A task's history. Reloads whenever the workspace changes.
final taskActivityProvider = FutureProvider.autoDispose.family<List<ActivityEntry>, String>((ref, taskId) async {
  await ref.watch(workspaceProvider.future);
  return ref.watch(workspaceRepositoryProvider).activity(taskId);
});

final workspaceProvider = AsyncNotifierProvider<WorkspaceController, Workspace>(
  WorkspaceController.new,
);

final workspaceSyncIssueProvider = NotifierProvider<WorkspaceSyncIssue, bool>(
  WorkspaceSyncIssue.new,
);

class WorkspaceSyncIssue extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(sessionProvider.select((session) => session.value?.id));
    return false;
  }

  void setIssue(bool issue) => state = issue;
}

class WorkspaceController extends AsyncNotifier<Workspace> {
  Future<void> _queue = Future.value();
  int _generation = 0;

  @override
  Future<Workspace> build() async {
    final userId = ref.watch(sessionProvider.select((session) => session.value?.id));
    final repository = ref.watch(workspaceRepositoryProvider);
    final generation = ++_generation;
    if (userId == null) return const Workspace();

    Timer? debounce;
    var initialLoadFinished = false;
    var refreshAfterLoad = false;
    void scheduleRefresh() {
      debounce?.cancel();
      debounce = Timer(const Duration(milliseconds: 220), () {
        if (generation == _generation) unawaited(refresh());
      });
    }
    final subscription = repository.changes(userId).listen((_) {
      if (initialLoadFinished) {
        scheduleRefresh();
      } else {
        refreshAfterLoad = true;
      }
    });
    ref.onDispose(() {
      _generation++;
      debounce?.cancel();
      unawaited(subscription.cancel());
    });
    try {
      return await repository.fetch();
    } finally {
      initialLoadFinished = true;
      if (refreshAfterLoad && generation == _generation) scheduleRefresh();
    }
  }

  Future<void> refresh() {
    if (ref.read(sessionProvider).value == null) return Future.value();
    final generation = _generation;
    final repository = ref.read(workspaceRepositoryProvider);
    return _serialize(() => _fetch(repository, generation));
  }

  Future<void> _fetch(WorkspaceRepository repository, int generation) async {
    if (generation != _generation) return;
    final lastGood = state.asData;
    if (lastGood == null) state = const AsyncLoading();
    final result = await AsyncValue.guard(repository.fetch);
    if (generation != _generation) return;
    ref.read(workspaceSyncIssueProvider.notifier).setIssue(result.hasError);
    if (!result.hasError || lastGood == null) state = result;
  }

  Future<T> _serialize<T>(Future<T> Function() work) {
    final next = _queue.then((_) => work());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<String?> _mutate(
    Operation operation,
    Json arguments, {
    Workspace Function(Workspace)? optimistic,
  }) {
    final repository = ref.read(workspaceRepositoryProvider);
    final generation = _generation;
    return _serialize(() async {
      if (generation != _generation) {
        throw const WorkspaceException('The session changed. Reopen the workspace.');
      }
      final before = state.asData?.value;
      if (before != null && optimistic != null) state = AsyncData(optimistic(before));
      late final String? result;
      try {
        result = await repository.mutate(operation, arguments);
      } catch (_) {
        if (before != null && optimistic != null && generation == _generation) {
          state = AsyncData(before);
        }
        rethrow;
      }
      await _fetch(repository, generation);
      return result;
    });
  }

  Future<String> createProject(String name, String description) async =>
      (await _mutate(Operation.createProject, {
        'p_name': name, 'p_description': description,
      }))!;

  Future<void> updateProject(Project project, {
    String? name, String? description, bool? archived,
  }) => _mutate(Operation.updateProject, {
    'p_id': project.id,
    'p_patch': {
      if (name != null && name != project.name) 'name': name,
      if (description != null && description != project.description) 'description': description,
      if (archived != null && archived != project.archived) 'is_archived': archived,
    },
  });

  /// Sets or clears a project's due date.
  Future<void> setProjectDueDate(String id, DateTime? due) => _mutate(Operation.updateProject, {
    'p_id': id,
    'p_patch': {'due_date': due == null ? null : dateKey(due)},
  });

  Future<void> deleteProject(String id) => _mutate(Operation.deleteProject, {'p_id': id});

  Future<void> addSection(String projectId, String name) => _mutate(
    Operation.addSection, {'p_project_id': projectId, 'p_name': name},
  );

  Future<void> renameSection(String id, String name) => _mutate(
    Operation.renameSection, {'p_id': id, 'p_name': name},
  );

  Future<void> shiftSection(String id, int direction) => _mutate(
    Operation.shiftSection, {'p_id': id, 'p_direction': direction},
  );

  Future<void> deleteSection(String id) => _mutate(Operation.deleteSection, {'p_id': id});

  Future<String> addTask({
    required String projectId, required String title, String? sectionId, String? parentId,
  }) async => (await _mutate(Operation.addTask, {
    'p_project_id': projectId, 'p_title': title, 'p_section_id': sectionId, 'p_parent_id': parentId,
  }))!;

  Future<void> updateTask(String id, Json patch) => _mutate(
    Operation.updateTask, {'p_id': id, 'p_patch': patch},
    optimistic: (workspace) {
      final task = workspace.task(id);
      return task == null ? workspace : workspace.replacingTask(task.withEdits(patch));
    },
  );

  Future<void> toggleTask(String id, bool completed) {
    final status = completed ? TaskStatus.done : TaskStatus.todo;
    return _mutate(Operation.updateTask, {
      'p_id': id, 'p_patch': {'status': status.key},
    }, optimistic: (workspace) {
      final task = workspace.task(id);
      return task == null ? workspace : workspace.replacingTask(task.withStatus(status));
    });
  }

  Future<void> moveTask(String id, String sectionId, {String? beforeId}) => _mutate(
    Operation.moveTask,
    {'p_id': id, 'p_section_id': sectionId, 'p_before_id': beforeId},
    optimistic: (workspace) {
      final task = workspace.task(id);
      if (task == null || id == beforeId) return workspace;
      final siblings = workspace.sectionTasks(sectionId).where((other) => other.id != id).toList();
      final index = beforeId == null ? siblings.length : siblings.indexWhere((other) => other.id == beforeId);
      if (index < 0) return workspace;
      final previous = index > 0 ? siblings[index - 1].position : null;
      final next = index < siblings.length ? siblings[index].position : null;
      return workspace.replacingTask(task.moveTo(sectionId, positionBetween(previous, next)));
    },
  );

  Future<void> deleteTask(String id) => _mutate(Operation.deleteTask, {'p_id': id});

  Future<void> addComment(String taskId, String body, {List<String> mentionIds = const []}) =>
      mentionIds.isEmpty
          ? _mutate(Operation.addComment, {'p_id': taskId, 'p_body': body})
          : _mutate(Operation.addCommentWithMentions, {
            'p_id': taskId, 'p_body': body, 'p_mention_ids': mentionIds,
          });

  Future<void> editComment(String commentId, String body) => _mutate(
    Operation.updateComment, {'p_id': commentId, 'p_body': body},
  );

  Future<void> deleteComment(String commentId) => _mutate(Operation.deleteComment, {'p_id': commentId});

  Future<String?> invite(String projectId, String email) => _mutate(
    Operation.invite, {'p_project_id': projectId, 'p_email': email},
  );

  Future<void> removeMember(String projectId, String userId) => _mutate(
    Operation.removeMember, {'p_project_id': projectId, 'p_user_id': userId},
  );

  Future<void> revokeInvite(String inviteId) => _mutate(Operation.revokeInvite, {'p_id': inviteId});

  Future<void> updateProfile(String name, String? avatarUrl) => _mutate(
    Operation.updateProfile, {'p_name': name, 'p_avatar_url': avatarUrl},
  );

  Future<String> uploadAvatar(Uint8List bytes, String mimeType) =>
      ref.read(workspaceRepositoryProvider).storeAvatar(bytes, mimeType);

  Future<void> removeAvatar(String url) => ref.read(workspaceRepositoryProvider).removeAvatar(url);

  // Companies ---------------------------------------------------------------

  Future<String> createCompany(String name) async =>
      (await _mutate(Operation.createCompany, {'p_name': name}))!;

  Future<void> renameCompany(String id, String name) => _mutate(
    Operation.updateCompany, {'p_id': id, 'p_name': name},
  );

  Future<void> deleteCompany(String id) => _mutate(Operation.deleteCompany, {'p_id': id});

  Future<void> addBranch(String companyId, String name, String location) => _mutate(
    Operation.addBranch, {'p_company_id': companyId, 'p_name': name, 'p_location': location},
  );

  Future<void> updateBranch(String id, String name, String location) => _mutate(
    Operation.updateBranch, {'p_id': id, 'p_name': name, 'p_location': location},
  );

  Future<void> deleteBranch(String id) => _mutate(Operation.deleteBranch, {'p_id': id});

  Future<void> addDepartment(String companyId, String name) => _mutate(
    Operation.addDepartment, {'p_company_id': companyId, 'p_name': name},
  );

  Future<void> renameDepartment(String id, String name) => _mutate(
    Operation.updateDepartment, {'p_id': id, 'p_name': name},
  );

  Future<void> deleteDepartment(String id) => _mutate(Operation.deleteDepartment, {'p_id': id});

  Future<String?> inviteToCompany(String companyId, String email, CompanyRole role) => _mutate(
    Operation.companyInvite, {'p_company_id': companyId, 'p_email': email, 'p_role': role.name},
  );

  Future<void> revokeCompanyInvite(String id) => _mutate(Operation.revokeCompanyInvite, {'p_id': id});

  Future<String> createCompanyLink(String companyId, CompanyRole role, {int? days = 7}) async =>
      (await _mutate(Operation.createCompanyLink, {
        'p_company_id': companyId, 'p_role': role.name, 'p_days': days,
      }))!;

  Future<void> revokeCompanyLink(String id) => _mutate(Operation.revokeCompanyLink, {'p_id': id});

  Future<String> joinCompany(String code) async =>
      (await _mutate(Operation.joinCompany, {'p_code': code.trim()}))!;

  Future<void> updateCompanyMember(String companyId, String userId, Json patch) => _mutate(
    Operation.updateCompanyMember, {'p_company_id': companyId, 'p_user_id': userId, 'p_patch': patch},
  );

  Future<void> removeCompanyMember(String companyId, String userId) => _mutate(
    Operation.removeCompanyMember, {'p_company_id': companyId, 'p_user_id': userId},
  );

  Future<void> setProjectCompany(String projectId, {String? companyId, String? branchId, String? departmentId}) =>
      _mutate(Operation.setProjectCompany, {
        'p_project_id': projectId,
        'p_company_id': companyId,
        'p_branch_id': companyId == null ? null : branchId,
        'p_department_id': companyId == null ? null : departmentId,
      });

  Future<String?> addProjectMember(String projectId, String userId, {ProjectRole role = ProjectRole.member}) => _mutate(
    Operation.addProjectMember, {'p_project_id': projectId, 'p_user_id': userId, 'p_role': role.name},
  );

  // Labels ------------------------------------------------------------------

  Future<String> addLabel(String projectId, String name, LabelColor color) async =>
      (await _mutate(Operation.addLabel, {'p_project_id': projectId, 'p_name': name, 'p_color': color.name}))!;

  Future<void> updateLabel(String id, String name, LabelColor color) => _mutate(
    Operation.updateLabel, {'p_id': id, 'p_name': name, 'p_color': color.name},
  );

  Future<void> deleteLabel(String id) => _mutate(Operation.deleteLabel, {'p_id': id});

  Future<void> setTaskLabels(String taskId, Set<String> labelIds) => _mutate(
    Operation.setTaskLabels, {'p_task_id': taskId, 'p_label_ids': labelIds.toList()},
    optimistic: (workspace) => Workspace(
      people: workspace.people, projects: workspace.projects, memberships: workspace.memberships,
      sections: workspace.sections, tasks: workspace.tasks, comments: workspace.comments,
      invites: workspace.invites, companies: workspace.companies, branches: workspace.branches,
      departments: workspace.departments, companyMembers: workspace.companyMembers,
      companyInvites: workspace.companyInvites, companyLinks: workspace.companyLinks,
      labels: workspace.labels,
      taskLabels: List.unmodifiable([
        ...workspace.taskLabels.where((link) => link.taskId != taskId),
        for (final id in labelIds) TaskLabel(taskId, id),
      ]),
    ),
  );

  // Roles, files, and review --------------------------------------------------

  Future<String?> inviteAs(String projectId, String email, ProjectRole role) => _mutate(
    Operation.inviteAs, {'p_project_id': projectId, 'p_email': email, 'p_role': role.name},
  );

  Future<void> setProjectRole(String projectId, String userId, ProjectRole role) => _mutate(
    Operation.setProjectRole, {'p_project_id': projectId, 'p_user_id': userId, 'p_role': role.name},
  );

  /// Uploads a file and attaches it to a task. Removes the upload if attaching fails.
  Future<void> attachFile(Task task, FileKind kind, String name, Uint8List bytes) async {
    final repository = ref.read(workspaceRepositoryProvider);
    final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
    final path = '${task.projectId}/${task.id}/${DateTime.now().microsecondsSinceEpoch}-$safeName';
    final mime = mimeTypeFor(name);
    await repository.storeFile(path, bytes, mime);
    try {
      await _mutate(Operation.addFile, {
        'p_task_id': task.id, 'p_kind': kind.name, 'p_name': name,
        'p_path': path, 'p_size': bytes.length, 'p_mime': mime,
      });
    } catch (_) {
      try {
        await repository.removeStoredFile(path);
      } catch (_) {
        // The stored copy is orphaned but private; the original error matters more.
      }
      rethrow;
    }
  }

  Future<void> removeFile(TaskFile file) async {
    await ref.read(workspaceRepositoryProvider).removeStoredFile(file.path);
    await _mutate(Operation.deleteFile, {'p_id': file.id});
  }

  Future<Uri> fileLink(TaskFile file) => ref.read(workspaceRepositoryProvider).fileLink(file.path);

  Future<void> submitTask(String taskId, String note) => _mutate(
    Operation.submitTask, {'p_id': taskId, 'p_note': note},
  );

  Future<void> reviewTask(String taskId, {required bool approve, String note = ''}) => _mutate(
    Operation.reviewTask, {'p_id': taskId, 'p_approve': approve, 'p_note': note},
  );
}

/// A content type from a file's extension, so downloads open in the right app.
String mimeTypeFor(String name) {
  final extension = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (extension) {
    'pdf' => 'application/pdf',
    'csv' => 'text/csv',
    'txt' => 'text/plain',
    'md' => 'text/markdown',
    'json' => 'application/json',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'svg' => 'image/svg+xml',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'zip' => 'application/zip',
    'mp4' => 'video/mp4',
    'mp3' => 'audio/mpeg',
    _ => 'application/octet-stream',
  };
}
