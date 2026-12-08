import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'workspace.dart';
import 'workspace_repository.dart';

class SupabaseWorkspaceRepository implements WorkspaceRepository {
  const SupabaseWorkspaceRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<Workspace> fetch() async {
    final snapshot = await _client.rpc('tf_workspace').timeout(
      const Duration(seconds: 20),
    );
    return Workspace.fromJson(snapshot as Json);
  }

  @override
  Future<String?> mutate(Operation operation, Json parameters) async {
    try {
      final result = await _client.rpc(operation.rpc, params: parameters);
      return result as String?;
    } on PostgrestException catch (error) {
      throw WorkspaceException(switch (error.code) {
        'TF001' => 'This item has changed or is no longer available. Refresh and try again.',
        'TF002' => 'A project needs at least one section.',
        'TF003' => 'That person no longer belongs to this project.',
        'TF004' => 'Only one level of subtasks is allowed.',
        'TF005' => error.message.contains('company')
            ? 'The company owner must stay in the company.'
            : 'The project owner must stay in the project.',
        'TF006' => 'This invite code is invalid or has expired.',
        'TF008' => 'A label with this name already exists in this project.',
        'TF007' => 'Only people in this project\'s company can be added.',
        // Access errors raised by the workspace API carry a readable reason.
        '42501' => error.message.startsWith('permission denied')
            ? 'Your role does not allow this action.'
            : '${error.message}.',
        '22023' || '23514' || '23503' => 'Check the information you entered and try again.',
        _ => 'Could not save the change. Refresh the workspace and try again.',
      });
    }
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
