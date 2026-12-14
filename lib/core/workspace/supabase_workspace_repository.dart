import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'offline_workspace_repository.dart';
import 'workspace.dart';
import 'workspace_repository.dart';

class SupabaseWorkspaceRepository implements RemoteWorkspaceRepository {
  const SupabaseWorkspaceRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<Workspace> fetch() async => Workspace.fromJson(await fetchSnapshot());

  /// The workspace as the server sends it, so it can be saved for offline use.
  @override
  Future<Json> fetchSnapshot() async {
    try {
      final snapshot = await _client.rpc('tf_workspace').timeout(const Duration(seconds: 20));
      return snapshot as Json;
    } on PostgrestException {
      rethrow;
    } catch (error) {
      throw _offline(error);
    }
  }

  /// Anything other than an answer from the database means the server was not reached.
  static Object _offline(Object error) =>
      error is WorkspaceException || error is AuthException ? error : const OfflineException();

  @override
  Future<String?> mutate(Operation operation, Json parameters) async {
    try {
      final result = await _client.rpc(operation.rpc, params: parameters);
      if (_notifies.contains(operation)) _sendNotifications();
      return result as String?;
    } on PostgrestException catch (error) {
      throw WorkspaceException(switch (error.code) {
        'TF001' => 'This item has changed or is no longer available. Refresh and try again.',
        'TF002' => 'A project needs at least one section.',
        'TF003' => '${error.message}.',
        'TF004' => 'Only one level of subtasks is allowed.',
        'TF005' => error.message.contains('company')
            ? 'The company owner must stay in the company.'
            : 'The project owner must stay in the project.',
        'TF006' => 'This invite code is invalid or has expired.',
        'TF009' || 'TF010' => '${error.message}.',
        'TF008' => 'A label with this name already exists in this project.',
        'TF007' => 'Only people in this project\'s company can be added.',
        // Access errors raised by the workspace API carry a readable reason.
        '42501' => error.message.startsWith('permission denied')
            ? 'Your role does not allow this action.'
            : '${error.message}.',
        '22023' || '23514' || '23503' => 'Check the information you entered and try again.',
        _ => 'Could not save the change. Refresh the workspace and try again.',
      });
    } catch (error) {
      throw _offline(error);
    }
  }

  static const _bucket = 'task-files';

  /// Changes that can queue push notifications for someone else.
  static const _notifies = {
    Operation.updateTask, Operation.addComment, Operation.addCommentWithMentions,
    Operation.submitTask, Operation.reviewTask,
  };

  /// Asks the server to send queued notifications now. Anything missed goes out with
  /// the next change, so failures here are ignored.
  void _sendNotifications() {
    unawaited(_client.functions.invoke('push').then((_) {}, onError: (Object _) {}));
  }
  static const _avatars = 'avatars';

  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) async {
    try {
      await _client.storage.from(_bucket).uploadBinary(
        path, bytes, fileOptions: FileOptions(contentType: mimeType),
      );
      return path;
    } on StorageException catch (error) {
      throw WorkspaceException(error.statusCode == '413'
          ? 'Files can be up to 25 MB.'
          : 'Could not upload the file. Check your connection and try again.');
    }
  }

  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) async {
    final user = _client.auth.currentUser;
    if (user == null) throw const WorkspaceException('Sign in again to change your photo.');
    final extension = switch (mimeType) {
      'image/png' => 'png', 'image/webp' => 'webp', 'image/gif' => 'gif', _ => 'jpg',
    };
    final path = '${user.id}/${DateTime.now().millisecondsSinceEpoch}.$extension';
    try {
      await _client.storage.from(_avatars).uploadBinary(
        path, bytes, fileOptions: FileOptions(contentType: mimeType),
      );
      return _client.storage.from(_avatars).getPublicUrl(path);
    } on StorageException {
      throw const WorkspaceException('Could not upload the photo. Use a JPG, PNG, WebP, or GIF up to 5 MB.');
    }
  }

  @override
  Future<void> removeAvatar(String url) async {
    const marker = '/storage/v1/object/public/$_avatars/';
    final start = url.indexOf(marker);
    if (start < 0) return;
    try {
      await _client.storage.from(_avatars).remove([Uri.decodeComponent(url.substring(start + marker.length))]);
    } on StorageException {
      // An old photo left behind does no harm.
    }
  }

  @override
  Future<Uri> fileLink(String path) async {
    try {
      return Uri.parse(await _client.storage.from(_bucket).createSignedUrl(path, 300));
    } on StorageException {
      throw const WorkspaceException('Could not open the file. It may have been removed.');
    }
  }

  @override
  Future<void> removeStoredFile(String path) async {
    try {
      await _client.storage.from(_bucket).remove([path]);
    } on StorageException {
      throw const WorkspaceException('Could not remove the file. Try again.');
    }
  }

  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) async {
    try {
      final response = await _client.functions
          .invoke('assistant', body: {...request, if (onText != null) 'stream': true})
          // Leaves room for the server to retry a busy model and try its fallback.
          .timeout(const Duration(seconds: 100));
      final data = response.data;
      // A streamed answer arrives as server-sent events; older servers send one JSON reply.
      if (data is Stream<List<int>>) return await _readAnswer(data, onText);
      return (data as Map).cast<String, dynamic>();
    } on FunctionException catch (error) {
      final details = error.details;
      final message = details is Map ? details['error'] as String? : null;
      throw WorkspaceException(message ?? switch (error.status) {
        404 => 'The assistant is not set up on the server yet.',
        429 => 'You have used today\'s assistant messages. Try again tomorrow.',
        _ => 'The assistant is unavailable right now. Try again in a minute.',
      });
    } on TimeoutException {
      throw const WorkspaceException('The assistant took too long to answer. Try again.');
    }
  }

  /// Reads the assistant's events: the reply so far, a restart, then the final answer or an error.
  static Future<Json> _readAnswer(Stream<List<int>> bytes, void Function(String replySoFar)? onText) async {
    var pending = '';
    await for (final chunk in bytes.transform(utf8.decoder).timeout(const Duration(seconds: 100))) {
      pending += chunk;
      int end;
      while ((end = pending.indexOf('\n\n')) >= 0) {
        final block = pending.substring(0, end);
        pending = pending.substring(end + 2);
        for (final line in const LineSplitter().convert(block)) {
          if (!line.startsWith('data:')) continue;
          final Object? event;
          try {
            event = jsonDecode(line.substring(5).trim());
          } on FormatException {
            continue;
          }
          if (event is! Map) continue;
          switch (event['type']) {
            case 'text':
              onText?.call(event['text'] as String? ?? '');
            case 'restart':
              onText?.call('');
            case 'done':
              return event.cast<String, dynamic>();
            case 'error':
              throw WorkspaceException(event['error'] as String? ?? 'The assistant is unavailable right now.');
          }
        }
      }
    }
    throw const WorkspaceException('The answer was cut off. Try again.');
  }

  @override
  Future<List<ActivityEntry>> activity(String taskId) async {
    final rows = await _client.rpc('tf_task_activity', params: {'p_task_id': taskId});
    return [for (final row in (rows as List<dynamic>).cast<Json>()) ActivityEntry.fromJson(row)];
  }

  @override
  Stream<void> changes(String userId) {
    final controller = StreamController<void>();
    RealtimeChannel? channel;

    void notify() {
      if (!controller.isClosed) controller.add(null);
    }

    controller.onListen = () {
      channel = _client
          .channel('workspace:$userId', opts: const RealtimeChannelConfig(private: true))
          .onBroadcast(event: 'workspace_changed', callback: (_) => notify())
          .subscribe((status, _) {
            if (status == RealtimeSubscribeStatus.subscribed) notify();
          });
    };
    controller.onCancel = () async {
      final subscription = channel;
      if (subscription != null) await _client.removeChannel(subscription);
    };
    return controller.stream;
  }
}
