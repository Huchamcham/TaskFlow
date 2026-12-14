import 'dart:typed_data';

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
  updateProfile('tf_update_profile'),
  createCompany('tf_create_company'),
  updateCompany('tf_update_company'),
  deleteCompany('tf_delete_company'),
  addBranch('tf_add_branch'),
  updateBranch('tf_update_branch'),
  deleteBranch('tf_delete_branch'),
  addDepartment('tf_add_department'),
  updateDepartment('tf_update_department'),
  deleteDepartment('tf_delete_department'),
  companyInvite('tf_company_invite'),
  revokeCompanyInvite('tf_revoke_company_invite'),
  createCompanyLink('tf_create_company_link'),
  revokeCompanyLink('tf_revoke_company_link'),
  joinCompany('tf_join_company'),
  updateCompanyMember('tf_update_company_member'),
  removeCompanyMember('tf_remove_company_member'),
  setProjectCompany('tf_set_project_company'),
  addProjectMember('tf_add_project_member'),
  addLabel('tf_add_label'),
  updateLabel('tf_update_label'),
  deleteLabel('tf_delete_label'),
  setTaskLabels('tf_set_task_labels'),
  inviteAs('tf_invite_as'),
  setProjectRole('tf_set_project_role'),
  addFile('tf_add_file'),
  deleteFile('tf_delete_file'),
  submitTask('tf_submit_task'),
  reviewTask('tf_review_task');

  const Operation(this.rpc);

  final String rpc;
}

abstract interface class WorkspaceRepository {
  Future<Workspace> fetch();

  Stream<void> changes(String userId);

  Future<String?> mutate(Operation operation, Json parameters);

  /// A task's history, newest first.
  Future<List<ActivityEntry>> activity(String taskId);

  /// Stores a file's bytes and returns its storage path.
  Future<String> storeFile(String path, Uint8List bytes, String mimeType);

  /// A short-lived link for opening a stored file.
  Future<Uri> fileLink(String path);

  Future<void> removeStoredFile(String path);

  /// Uploads a profile photo for the signed-in person and returns its public link.
  Future<String> storeAvatar(Uint8List bytes, String mimeType);

  /// Deletes a photo uploaded with [storeAvatar]. Other links are left alone.
  Future<void> removeAvatar(String url);

  /// Sends one request to the AI assistant and returns its JSON answer.
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText});
}

class WorkspaceException implements Exception {
  const WorkspaceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The server could not be reached, as opposed to the server refusing a change.
class OfflineException extends WorkspaceException {
  const OfflineException([super.message = "You're offline. This needs an internet connection."]);
}
