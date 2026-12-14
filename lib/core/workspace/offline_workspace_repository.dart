import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../device_preferences.dart';
import 'demo_workspace_repository.dart';
import 'workspace.dart';
import 'workspace_repository.dart';

/// The server side: a workspace repository that can also return the raw snapshot.
abstract interface class RemoteWorkspaceRepository implements WorkspaceRepository {
  Future<Json> fetchSnapshot();
}

/// How the phone's copy of the workspace relates to the server.
@immutable
class SyncStatus {
  const SyncStatus({this.offline = false, this.pending = 0, this.synced = 0, this.failed = const []});

  /// The server could not be reached the last time the app tried.
  final bool offline;

  /// Changes made offline that are waiting to be sent.
  final int pending;

  /// Changes sent in the last sync, reported once.
  final int synced;

  /// Changes the server refused when they were sent, reported once.
  final List<String> failed;

  SyncStatus copyWith({bool? offline, int? pending, int? synced, List<String>? failed}) => SyncStatus(
    offline: offline ?? this.offline,
    pending: pending ?? this.pending,
    synced: synced ?? this.synced,
    failed: failed ?? this.failed,
  );
}

/// The Supabase workspace, with a saved copy for offline use.
///
/// Every successful load is saved on the phone. When the server cannot be reached, the
/// saved copy is shown, and everyday changes are applied to it and queued. The queue is
/// sent in order the next time the server answers; ids of things created offline are
/// swapped for the server's ids as they are created.
class OfflineWorkspaceRepository implements WorkspaceRepository {
  OfflineWorkspaceRepository(this._remote, this._preferences, this.userId)
    : _local = DemoWorkspaceRepository(
        _preferences, key: 'taskflow.offline.$userId.workspace', actorId: userId, seeded: false,
      ) {
    unawaited(_readQueue().then((queue) => _report(pending: queue.items.length), onError: (Object _) {}));
  }

  final RemoteWorkspaceRepository _remote;
  final DevicePreferences _preferences;
  final String userId;
  final DemoWorkspaceRepository _local;

  final status = ValueNotifier(const SyncStatus());

  String get _queueKey => 'taskflow.offline.$userId.queue';

  /// Changes that can be made offline. Others need the server: they touch files,
  /// invitations, or company membership, or create things the server fills in.
  static const offlineChanges = {
    Operation.updateProject, Operation.deleteProject,
    Operation.addSection, Operation.renameSection, Operation.shiftSection, Operation.deleteSection,
    Operation.addTask, Operation.updateTask, Operation.moveTask, Operation.deleteTask,
    Operation.addComment, Operation.addCommentWithMentions, Operation.updateComment, Operation.deleteComment,
    Operation.updateProfile,
    Operation.addLabel, Operation.updateLabel, Operation.deleteLabel, Operation.setTaskLabels,
    Operation.submitTask, Operation.reviewTask,
  };

  var _flushing = Future<void>.value();
  DateTime? _wentOffline;

  /// Right after the server was unreachable, skip straight to the saved copy instead of
  /// waiting for another network timeout. The retry timer checks again soon.
  bool get _recentlyOffline =>
      _wentOffline != null && DateTime.now().difference(_wentOffline!) < const Duration(seconds: 10);

  void _report({bool? offline, int? pending, int? synced, List<String>? failed}) {
    if (offline == true && !_recentlyOffline) _wentOffline = DateTime.now();
    if (offline == false) _wentOffline = null;
    status.value = status.value.copyWith(offline: offline, pending: pending, synced: synced, failed: failed);
  }

  /// Makes the next load try the server, as when the person taps Retry.
  void retryNow() => _wentOffline = null;

  /// Clears the one-time "synced" and "failed" reports after the app has shown them.
  void acknowledge() => _report(synced: 0, failed: const []);

  @override
  Future<Workspace> fetch() async {
    try {
      if (_recentlyOffline) throw const OfflineException();
      await flush();
      final snapshot = await _remote.fetchSnapshot();
      if ((await _readQueue()).items.isEmpty) await _local.save(snapshot);
      _report(offline: false);
      return Workspace.fromJson(snapshot);
    } on OfflineException {
      _report(offline: true);
      if (await _local.hasSaved()) return _local.fetch();
      rethrow;
    }
  }

  @override
  Future<String?> mutate(Operation operation, Json parameters) async {
    if (!offlineChanges.contains(operation)) {
      try {
        return await _remote.mutate(operation, parameters);
      } on OfflineException {
        _report(offline: true);
        throw const OfflineException("You're offline. This change needs an internet connection.");
      }
    }
    try {
      if (_recentlyOffline) throw const OfflineException();
      await flush();
      final result = await _remote.mutate(operation, parameters);
      _report(offline: false);
      return result;
    } on OfflineException {
      if (!await _local.hasSaved()) rethrow;
      // Check and apply the change on the saved copy first, so a mistake shows now.
      final result = await _local.mutate(operation, parameters);
      final queue = await _readQueue();
      queue.items.add(_QueuedChange(operation, parameters, result));
      await _writeQueue(queue);
      _report(offline: true, pending: queue.items.length);
      return result;
    }
  }

  /// Sends queued changes in order. Stops at the first one the server cannot be reached for.
  Future<void> flush() => _flushing = _flushing.then((_) => _flush(), onError: (Object _) => _flush());

  Future<void> _flush() async {
    final queue = await _readQueue();
    if (queue.items.isEmpty) return;
    var sent = 0;
    final failed = <String>[];
    try {
      while (queue.items.isNotEmpty) {
        final change = queue.items.first;
        try {
          final result = await _remote.mutate(change.operation, _swapIds(change.parameters, queue.ids) as Json);
          final local = change.localResult;
          if (local != null && result != null && local.startsWith('local-')) queue.ids[local] = result;
          sent++;
        } on OfflineException {
          rethrow;
        } on WorkspaceException catch (error) {
          failed.add('${_describe(change.operation)}: ${error.message}');
        }
        queue.items.removeAt(0);
        await _writeQueue(queue);
      }
      queue.ids.clear();
      await _writeQueue(queue);
      _report(offline: false);
    } finally {
      _report(
        pending: queue.items.length,
        synced: status.value.synced + sent,
        failed: [...status.value.failed, ...failed],
      );
    }
  }

  static Object? _swapIds(Object? value, Map<String, String> ids) => switch (value) {
    final String text => ids[text] ?? text,
    final Map<String, dynamic> map => {for (final MapEntry(:key, :value) in map.entries) key: _swapIds(value, ids)},
    final List<dynamic> list => [for (final item in list) _swapIds(item, ids)],
    _ => value,
  };

  static String _describe(Operation operation) => switch (operation) {
    Operation.addTask => 'Adding a task',
    Operation.updateTask || Operation.moveTask => 'Changing a task',
    Operation.deleteTask => 'Deleting a task',
    Operation.addComment || Operation.addCommentWithMentions => 'A comment',
    Operation.updateComment || Operation.deleteComment => 'Changing a comment',
    Operation.submitTask => 'Submitting a task',
    Operation.reviewTask => 'Reviewing a task',
    Operation.updateProfile => 'Your profile',
    _ => 'A change',
  };

  Future<_Queue> _readQueue() async {
    try {
      final raw = await _preferences.read(_queueKey);
      if (raw == null || raw.isEmpty) return _Queue([], {});
      final json = jsonDecode(raw) as Json;
      return _Queue(
        [for (final item in (json['items'] as List<dynamic>? ?? [])) ?_QueuedChange.fromJson(item)],
        {for (final MapEntry(:key, :value) in (json['ids'] as Json? ?? {}).entries) key: value as String},
      );
    } catch (_) {
      return _Queue([], {});
    }
  }

  Future<void> _writeQueue(_Queue queue) => _preferences.write(_queueKey, jsonEncode({
    'items': [for (final item in queue.items) item.toJson()],
    'ids': queue.ids,
  }));

  // Files, the assistant, and live updates always need the server.

  @override
  Stream<void> changes(String userId) => _remote.changes(userId);

  @override
  Future<List<ActivityEntry>> activity(String taskId) async {
    try {
      return await _remote.activity(taskId);
    } catch (_) {
      if (status.value.offline) return const [];
      rethrow;
    }
  }

  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) => _remote.storeFile(path, bytes, mimeType);
  @override
  Future<Uri> fileLink(String path) => _remote.fileLink(path);
  @override
  Future<void> removeStoredFile(String path) => _remote.removeStoredFile(path);
  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) => _remote.storeAvatar(bytes, mimeType);
  @override
  Future<void> removeAvatar(String url) => _remote.removeAvatar(url);
  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) =>
      _remote.askAssistant(request, onText: onText);
}

class _Queue {
  _Queue(this.items, this.ids);
  final List<_QueuedChange> items;

  /// Ids created offline, mapped to the ids the server gave them.
  final Map<String, String> ids;
}

class _QueuedChange {
  const _QueuedChange(this.operation, this.parameters, this.localResult);

  final Operation operation;
  final Json parameters;
  final String? localResult;

  static _QueuedChange? fromJson(Object? json) {
    if (json is! Map) return null;
    final operation = Operation.values.where((value) => value.name == json['operation']).firstOrNull;
    final parameters = json['parameters'];
    if (operation == null || parameters is! Map) return null;
    return _QueuedChange(operation, Map<String, dynamic>.from(parameters), json['local'] as String?);
  }

  Json toJson() => {'operation': operation.name, 'parameters': parameters, 'local': localResult};
}
