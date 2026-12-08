import 'workspace.dart';

enum Operation {
  createProject('tf_create_project'),
  updateProject('tf_update_project'),
  deleteProject('tf_delete_project'),
  addSection('tf_add_section'),
  renameSection('tf_rename_section'),
  shiftSection('tf_shift_section'),
  deleteSection('tf_delete_section'),
  addTask('tf_add_task'),
  updateTask('tf_update_task'),
  moveTask('tf_move_task'),
  deleteTask('tf_delete_task'),
  addComment('tf_add_comment'),
  addCommentWithMentions('tf_add_comment_with_mentions'),
  updateComment('tf_update_comment'),
  deleteComment('tf_delete_comment'),
  invite('tf_invite'),
  removeMember('tf_remove_member'),
  revokeInvite('tf_revoke_invite'),
  updateProfile('tf_update_profile');

  const Operation(this.rpc);

  final String rpc;
}

abstract interface class WorkspaceRepository {
  Future<Workspace> fetch();

  Stream<void> changes(String userId);

  Future<String?> mutate(Operation operation, Json parameters);
}

class WorkspaceException implements Exception {
  const WorkspaceException(this.message);

  final String message;

  @override
  String toString() => message;
}
