import 'dart:convert';
import 'dart:typed_data';

import '../../features/auth/auth_repository.dart';
import '../device_preferences.dart';
import 'demo_seed.dart';
import 'workspace.dart';
import 'workspace_repository.dart';

/// Keeps a whole workspace as JSON on the device and applies changes to it locally.
/// Demo mode uses it with sample data; offline mode uses it over a saved copy of the
/// signed-in person's workspace.
class DemoWorkspaceRepository implements WorkspaceRepository {
  DemoWorkspaceRepository(this._preferences, {this.key = storageKey, this.actorId = demoUserId, bool seeded = true})
    : _seed = seeded ? jsonEncode(demoSeed(DateTime.now())) : null;

  static const storageKey = 'taskflow.demo.workspace.v2';
  final DevicePreferences _preferences;
  final String key;
  final String actorId;
  final String? _seed;
  int _sequence = 0;

  Future<Json> _load() async {
    final saved = await _preferences.read(key) ?? _seed;
    if (saved == null) throw const WorkspaceException('This workspace has not been saved on this phone yet.');
    return jsonDecode(saved) as Json;
  }

  /// Replaces the saved workspace, such as with a fresh copy from the server.
  Future<void> save(Json snapshot) => _preferences.write(key, jsonEncode(snapshot));

  /// The saved workspace as JSON.
  Future<Json> snapshot() => _load();

  /// Whether a saved workspace exists.
  Future<bool> hasSaved() async => await _preferences.read(key) != null || _seed != null;

  @override
  Future<Workspace> fetch() async => Workspace.fromJson(await _load());

  @override
  Stream<void> changes(String userId) => const Stream.empty();

  // Demo mode keeps file names and sizes only; there is no server to hold the bytes.
  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) async => path;

  @override
  Future<Uri> fileLink(String path) async => throw const WorkspaceException(
    'Files open once TaskFlow is connected to Supabase. Demo mode saves only the file name.',
  );

  @override
  Future<void> removeStoredFile(String path) async {}

  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) async => throw const WorkspaceException(
    'Profile photos work once TaskFlow is connected to Supabase.',
  );

  @override
  Future<void> removeAvatar(String url) async {}

  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) async => throw const WorkspaceException(
    'The assistant works once TaskFlow is connected to Supabase. Demo mode has no server to run it.',
  );

  @override
  Future<List<ActivityEntry>> activity(String taskId) async {
    final rows = ((await _load())['task_activity'] as List<dynamic>? ?? []).cast<Json>();
    return [
      for (final row in rows.reversed)
        if (row['task_id'] == taskId) ActivityEntry.fromJson(row),
    ];
  }

  @override
  Future<String?> mutate(Operation operation, Json p) async {
    final data = _DemoData(await _load(), actorId);
    final id = 'local-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
    final result = switch (operation) {
      Operation.createProject => data.createProject(id, p),
      Operation.updateProject => data.updateProject(p),
      Operation.deleteProject => data.deleteProject(p['p_id'] as String),
      Operation.addSection => data.addSection(id, p),
      Operation.renameSection => data.renameSection(p),
      Operation.shiftSection => data.shiftSection(p),
      Operation.deleteSection => data.deleteSection(p['p_id'] as String),
      Operation.addTask => data.addTask(id, p),
      Operation.updateTask => data.updateTask(p),
      Operation.moveTask => data.moveTask(p),
      Operation.deleteTask => data.deleteTask(p['p_id'] as String),
      Operation.addComment || Operation.addCommentWithMentions => data.addComment(id, p),
      Operation.updateComment => data.updateComment(p),
      Operation.deleteComment => data.deleteComment(p['p_id'] as String),
      Operation.invite => data.invite(id, p),
      Operation.removeMember => data.removeMember(p),
      Operation.revokeInvite => data.revokeInvite(p['p_id'] as String),
      Operation.updateProfile => data.updateProfile(p),
      Operation.createCompany => data.createCompany(id, p),
      Operation.updateCompany => data.updateCompany(p),
      Operation.deleteCompany => data.deleteCompany(p['p_id'] as String),
      Operation.addBranch => data.addBranch(id, p),
      Operation.updateBranch => data.updateBranch(p),
      Operation.deleteBranch => data.deleteBranch(p['p_id'] as String),
      Operation.addDepartment => data.addDepartment(id, p),
      Operation.updateDepartment => data.updateDepartment(p),
      Operation.deleteDepartment => data.deleteDepartment(p['p_id'] as String),
      Operation.companyInvite => data.companyInvite(id, p),
      Operation.revokeCompanyInvite => data.removeRow('company_invites', p['p_id'] as String),
      Operation.createCompanyLink => data.createCompanyLink(id, p),
      Operation.revokeCompanyLink => data.removeRow('company_invite_links', p['p_id'] as String),
      Operation.joinCompany => data.joinCompany(p),
      Operation.updateCompanyMember => data.updateCompanyMember(p),
      Operation.removeCompanyMember => data.removeCompanyMember(p),
      Operation.setProjectCompany => data.setProjectCompany(p),
      Operation.addProjectMember => data.addProjectMember(p),
      Operation.addLabel => data.addLabel(id, p),
      Operation.updateLabel => data.updateLabel(p),
      Operation.deleteLabel => data.deleteLabel(p['p_id'] as String),
      Operation.setTaskLabels => data.setTaskLabels(p),
      Operation.inviteAs => data.invite(id, p),
      Operation.setProjectRole => data.setProjectRole(p),
      Operation.addFile => data.addFile(id, p),
      Operation.deleteFile => data.deleteFile(p['p_id'] as String),
      Operation.submitTask => data.submitTask(p),
      Operation.reviewTask => data.reviewTask(p),
    };
    await _preferences.write(key, jsonEncode(data.json));
    return result;
  }
}

class _DemoData {
  _DemoData(this.json, this.actor);

  final Json json;

  /// The person making the changes: the demo user, or the signed-in person while offline.
  final String actor;

  // Workspaces saved by older versions have no company tables yet.
  List<Json> _rows(String table) => ((json[table] ??= <dynamic>[]) as List<dynamic>).cast<Json>();

  Json _byId(String table, String id) =>
      _rows(table).where((row) => row['id'] == id).firstOrNull ??
      (throw const WorkspaceException('This item is no longer available.'));

  List<Json> _sectionRows(String projectId) => _rows('sections')
      .where((row) => row['project_id'] == projectId)
      .toList()
    ..sort(_compareRows);

  static double _position(Json row) => (row['position'] as num).toDouble();

  static int _compareRows(Json a, Json b) =>
      comparePosition(_position(a), a['id'] as String, _position(b), b['id'] as String);

  String createProject(String id, Json p) {
    _rows('projects').add({
      'id': id,
      'name': p['p_name'],
      'description': p['p_description'],
      'owner_id': actor,
      'is_archived': false,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _rows('project_members').add({
      'project_id': id, 'user_id': actor, 'role': 'owner',
    });
    for (final (index, label) in ['To Do', 'In Progress', 'Done'].indexed) {
      addSection('$id-section-$index', {'p_project_id': id, 'p_name': label});
    }
    return id;
  }

  String? updateProject(Json p) {
    final project = _byId('projects', p['p_id'] as String);
    project.addAll(p['p_patch'] as Json);
    return null;
  }

  String? deleteProject(String id) {
    final taskIds = _rows('tasks')
        .where((task) => task['project_id'] == id)
        .map((task) => task['id'])
        .toSet();
    _rows('comments').removeWhere((comment) => taskIds.contains(comment['task_id']));
    for (final table in ['project_members', 'project_invites', 'sections', 'tasks', 'labels', 'task_labels', 'task_files']) {
      _rows(table).removeWhere((row) => row['project_id'] == id);
    }
    _rows('projects').removeWhere((project) => project['id'] == id);
    return null;
  }

  String addSection(String id, Json p) {
    final projectId = p['p_project_id'] as String;
    _byId('projects', projectId);
    final last = _sectionRows(projectId).lastOrNull;
    _rows('sections').add({
      'id': id,
      'project_id': projectId,
      'name': p['p_name'],
      'position': positionBetween(last == null ? null : _position(last), null),
    });
    return id;
  }

  String? renameSection(Json p) {
    _byId('sections', p['p_id'] as String)['name'] = p['p_name'];
    return null;
  }

  String? shiftSection(Json p) {
    final section = _byId('sections', p['p_id'] as String);
    final siblings = _sectionRows(section['project_id'] as String);
    final target = siblings.indexOf(section) + (p['p_direction'] as int);
    if (target < 0 || target >= siblings.length) return null;
    final position = section['position'];
    section['position'] = siblings[target]['position'];
    siblings[target]['position'] = position;
    return null;
  }

  String? deleteSection(String id) {
    final section = _byId('sections', id);
    final projectId = section['project_id'] as String;
    final fallback = _sectionRows(projectId).where((row) => row['id'] != id).firstOrNull;
    if (fallback == null) {
      throw const WorkspaceException('A project needs at least one section.');
    }
    final tasks = _rows('tasks');
    var position = nextPosition(tasks.where((task) => task['section_id'] == fallback['id']));
    for (final task in tasks.where((task) => task['section_id'] == id).toList()..sort(_compareRows)) {
      task['section_id'] = fallback['id'];
      task['position'] = position;
      position += 1000;
    }
    _rows('sections').remove(section);
    return null;
  }

  String addTask(String id, Json p) {
    final projectId = p['p_project_id'] as String;
    final sectionId = p['p_section_id'] as String?;
    final parentId = p['p_parent_id'] as String?;
    if (parentId != null) {
      final parent = _byId('tasks', parentId);
      if (parent['project_id'] != projectId || parent['parent_task_id'] != null || sectionId != null) {
        throw const WorkspaceException('Choose a main task in this project.');
      }
    } else if (sectionId == null || _byId('sections', sectionId)['project_id'] != projectId) {
      throw const WorkspaceException('Choose a section in this project.');
    }
    final tasks = _rows('tasks');
    final siblings = tasks.where((task) => parentId != null
        ? task['parent_task_id'] == parentId
        : task['section_id'] == sectionId);
    tasks.add({
      'id': id,
      'title': p['p_title'],
      'project_id': projectId,
      'section_id': sectionId,
      'parent_task_id': parentId,
      'status': 'todo',
      'priority': 'medium',
      'position': nextPosition(siblings),
    });
    _log(id, 'created');
    return id;
  }

  String? updateTask(Json p) {
    final task = _byId('tasks', p['p_id'] as String);
    final patch = p['p_patch'] as Json;
    final projectId = task['project_id'] as String;
    _requireEdit(projectId);
    if (patch.containsKey('assignee_id')) {
      final assignee = patch['assignee_id'] as String?;
      if (assignee != null) {
        final role = _roleOf(projectId, assignee);
        if (role == null) throw const WorkspaceException('Assign the task to someone in the project or its company.');
        if (role == 'viewer') throw const WorkspaceException('Viewers cannot be assigned tasks.');
        final members = _rows('project_members');
        if (!members.any((row) => row['project_id'] == projectId && row['user_id'] == assignee)) {
          members.add({'project_id': projectId, 'user_id': assignee, 'role': 'member'});
        }
      }
      task['assigned_by'] = assignee == null
          ? null
          : assignee != task['assignee_id'] ? actor : task['assigned_by'];
    }
    final status = patch['status'];
    if (status == 'in_review' && task['status'] != 'in_review') {
      throw const WorkspaceException('Use Submit for review.');
    }
    final reviewed = task['assignee_id'] != null && task['assigned_by'] != null &&
        task['assignee_id'] != task['assigned_by'];
    if (status == 'done' && task['status'] != 'done' && reviewed &&
        task['assigned_by'] != actor && !_isOwner(projectId)) {
      throw WorkspaceException(task['assignee_id'] == actor
          ? 'Submit this task for review instead.'
          : 'Only the person who assigned this task can approve it.');
    }
    final before = Json.of(task);
    task.addAll(patch);
    task['completed_at'] = task['status'] == 'done'
        ? task['completed_at'] ?? DateTime.now().toUtc().toIso8601String()
        : null;
    final id = task['id'] as String;
    void changed(String field, String kind, {bool values = true}) {
      if (patch.containsKey(field) && before[field] != task[field]) {
        _log(id, kind, values ? {'from': before[field], 'to': task[field]} : const {});
      }
    }
    changed('title', 'renamed');
    changed('description', 'described', values: false);
    changed('status', 'status');
    changed('assignee_id', 'assigned');
    changed('due_date', 'due');
    changed('priority', 'priority');
    if (patch.containsKey('recurrence') && before['recurrence'] != task['recurrence']) {
      _log(id, 'recurrence', {'to': task['recurrence']});
    }
    if (before['status'] != 'done' && task['status'] == 'done') _repeat(task);
    return null;
  }

  String? moveTask(Json p) {
    final task = _byId('tasks', p['p_id'] as String);
    final destination = _byId('sections', p['p_section_id'] as String);
    if (task['parent_task_id'] != null || task['project_id'] != destination['project_id']) {
      throw const WorkspaceException('Choose a section in this project.');
    }
    final beforeId = p['p_before_id'];
    if (beforeId == task['id']) return null;
    final cards = _rows('tasks')
        .where((row) => row != task && row['section_id'] == destination['id'])
        .toList()..sort(_compareRows);
    final index = beforeId == null ? cards.length : cards.indexWhere((row) => row['id'] == beforeId);
    if (index < 0) throw const WorkspaceException('That card has moved. Try again.');
    double? lower() => index == 0 ? null : _position(cards[index - 1]);
    double? upper() => index == cards.length ? null : _position(cards[index]);
    if (lower() != null && upper() != null && upper()! - lower()! < 0.0001) {
      for (final (i, row) in cards.indexed) {
        row['position'] = (i + 1) * 1000;
      }
    }
    final from = task['section_id'];
    task['section_id'] = destination['id'];
    task['position'] = positionBetween(lower(), upper());
    if (from != destination['id']) {
      final source = _rows('sections').where((row) => row['id'] == from).firstOrNull;
      _log(task['id'] as String, 'moved', {'from': source?['name'], 'to': destination['name']});
    }
    return null;
  }

  String? deleteTask(String id) {
    final ids = _rows('tasks')
        .where((task) => task['parent_task_id'] == id)
        .map((task) => task['id'])
        .toSet()..add(id);
    _rows('tasks').removeWhere((task) => ids.contains(task['id']));
    _rows('comments').removeWhere((comment) => ids.contains(comment['task_id']));
    _rows('task_labels').removeWhere((link) => ids.contains(link['task_id']));
    _rows('task_activity').removeWhere((entry) => ids.contains(entry['task_id']));
    _rows('task_files').removeWhere((file) => ids.contains(file['task_id']));
    return null;
  }

  String addComment(String id, Json p) {
    final taskId = p['p_id'] as String;
    _byId('tasks', taskId);
    _rows('comments').add({
      'id': id,
      'task_id': taskId,
      'author_id': actor,
      'body': p['p_body'],
      'mention_ids': p['p_mention_ids'] ?? const <String>[],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _log(taskId, 'commented');
    return id;
  }

  String? updateComment(Json p) {
    _ownComment(p['p_id'] as String)['body'] = p['p_body'];
    return null;
  }

  String? deleteComment(String id) {
    _rows('comments').remove(_ownComment(id));
    return null;
  }

  Json _ownComment(String id) {
    final comment = _byId('comments', id);
    if (comment['author_id'] != actor) {
      throw const WorkspaceException('Only the author can change this comment.');
    }
    return comment;
  }

  String invite(String id, Json p) {
    final projectId = p['p_project_id'] as String;
    final email = (p['p_email'] as String).trim().toLowerCase();
    _byId('projects', projectId);
    final person = _rows('profiles').where((row) => row['demo_email'] == email).firstOrNull;
    if (person != null) {
      final rows = _rows('project_members');
      if (rows.any((row) => row['project_id'] == projectId && row['user_id'] == person['id'])) {
        return 'already_member';
      }
      rows.add({'project_id': projectId, 'user_id': person['id'], 'role': p['p_role'] ?? 'member'});
      return 'added';
    }
    final invites = _rows('project_invites');
    invites.removeWhere((row) => row['project_id'] == projectId && row['email'] == email);
    invites.add({'id': id, 'project_id': projectId, 'email': email, 'role': p['p_role'] ?? 'member'});
    return 'pending';
  }

  String? removeMember(Json p) {
    final projectId = p['p_project_id'];
    final userId = p['p_user_id'];
    if (userId == actor) {
      throw const WorkspaceException('The project owner must stay in the project.');
    }
    _rows('project_members').removeWhere((row) =>
      row['project_id'] == projectId && row['user_id'] == userId);
    for (final task in _rows('tasks').where((row) =>
        row['project_id'] == projectId && row['assignee_id'] == userId)) {
      task['assignee_id'] = null;
    }
    return null;
  }

  String? revokeInvite(String id) {
    _rows('project_invites').removeWhere((row) => row['id'] == id);
    return null;
  }

  String? updateProfile(Json p) {
    _byId('profiles', actor).addAll({
      'full_name': p['p_name'],
      'avatar_url': p['p_avatar_url'],
    });
    return null;
  }

  double nextPosition(Iterable<Json> items) {
    final sorted = items.toList()..sort(_compareRows);
    return positionBetween(sorted.isEmpty ? null : _position(sorted.last), null);
  }

  // Companies ---------------------------------------------------------------

  CompanyRole? _role(String companyId) => _rows('company_members')
      .where((row) => row['company_id'] == companyId && row['user_id'] == actor)
      .map((row) => CompanyRole.fromKey(row['role'] as String?))
      .firstOrNull;

  void _requireAdmin(String companyId) {
    _byId('companies', companyId);
    if (_role(companyId)?.canManage != true) {
      throw const WorkspaceException('Company role does not allow this action.');
    }
  }

  void _checkGrantable(String companyId, CompanyRole role) {
    if (role == CompanyRole.owner) throw const WorkspaceException('Choose the admin or member role.');
    if (role == CompanyRole.admin && _role(companyId) != CompanyRole.owner) {
      throw const WorkspaceException('Only the company owner can make admins.');
    }
  }

  String createCompany(String id, Json p) {
    _rows('companies').add({
      'id': id,
      'name': p['p_name'],
      'owner_id': actor,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _rows('company_members').add({'company_id': id, 'user_id': actor, 'role': 'owner', 'job_title': ''});
    return id;
  }

  String? updateCompany(Json p) {
    final id = p['p_id'] as String;
    _requireAdmin(id);
    _byId('companies', id)['name'] = p['p_name'];
    return null;
  }

  String? deleteCompany(String id) {
    if (_role(id) != CompanyRole.owner) {
      throw const WorkspaceException('Only the company owner can delete the company.');
    }
    for (final project in _rows('projects').where((row) => row['company_id'] == id)) {
      project..['company_id'] = null..['branch_id'] = null..['department_id'] = null;
    }
    for (final table in ['branches', 'departments', 'company_members', 'company_invites', 'company_invite_links']) {
      _rows(table).removeWhere((row) => row['company_id'] == id);
    }
    _rows('companies').removeWhere((row) => row['id'] == id);
    return null;
  }

  String addBranch(String id, Json p) {
    final companyId = p['p_company_id'] as String;
    _requireAdmin(companyId);
    _rows('branches').add({'id': id, 'company_id': companyId, 'name': p['p_name'], 'location': p['p_location'] ?? ''});
    return id;
  }

  String? updateBranch(Json p) {
    final branch = _byId('branches', p['p_id'] as String);
    _requireAdmin(branch['company_id'] as String);
    branch..['name'] = p['p_name']..['location'] = p['p_location'] ?? '';
    return null;
  }

  String? deleteBranch(String id) {
    final branch = _byId('branches', id);
    _requireAdmin(branch['company_id'] as String);
    for (final table in ['company_members', 'projects']) {
      for (final row in _rows(table).where((row) => row['branch_id'] == id)) {
        row['branch_id'] = null;
      }
    }
    _rows('branches').remove(branch);
    return null;
  }

  String addDepartment(String id, Json p) {
    final companyId = p['p_company_id'] as String;
    _requireAdmin(companyId);
    _rows('departments').add({'id': id, 'company_id': companyId, 'name': p['p_name']});
    return id;
  }

  String? updateDepartment(Json p) {
    final department = _byId('departments', p['p_id'] as String);
    _requireAdmin(department['company_id'] as String);
    department['name'] = p['p_name'];
    return null;
  }

  String? deleteDepartment(String id) {
    final department = _byId('departments', id);
    _requireAdmin(department['company_id'] as String);
    for (final table in ['company_members', 'projects']) {
      for (final row in _rows(table).where((row) => row['department_id'] == id)) {
        row['department_id'] = null;
      }
    }
    _rows('departments').remove(department);
    return null;
  }

  String companyInvite(String id, Json p) {
    final companyId = p['p_company_id'] as String;
    final email = (p['p_email'] as String).trim().toLowerCase();
    final role = CompanyRole.fromKey(p['p_role'] as String?);
    _requireAdmin(companyId);
    _checkGrantable(companyId, role);
    final person = _rows('profiles').where((row) => row['demo_email'] == email).firstOrNull;
    if (person != null) {
      final members = _rows('company_members');
      if (members.any((row) => row['company_id'] == companyId && row['user_id'] == person['id'])) {
        return 'already_member';
      }
      members.add({'company_id': companyId, 'user_id': person['id'], 'role': role.name, 'job_title': ''});
      return 'added';
    }
    final invites = _rows('company_invites');
    invites.removeWhere((row) => row['company_id'] == companyId && row['email'] == email);
    invites.add({'id': id, 'company_id': companyId, 'email': email, 'role': role.name});
    return 'pending';
  }

  String createCompanyLink(String id, Json p) {
    final companyId = p['p_company_id'] as String;
    final role = CompanyRole.fromKey(p['p_role'] as String?);
    _requireAdmin(companyId);
    _checkGrantable(companyId, role);
    final days = p['p_days'] as int?;
    final code = 'DEMO${DateTime.now().microsecondsSinceEpoch.toRadixString(36).toUpperCase()}';
    _rows('company_invite_links').add({
      'id': id,
      'company_id': companyId,
      'code': code,
      'role': role.name,
      'expires_at': days == null ? null : DateTime.now().add(Duration(days: days)).toUtc().toIso8601String(),
      'uses': 0,
    });
    return code;
  }

  String? removeRow(String table, String id) {
    final row = _byId(table, id);
    _requireAdmin(row['company_id'] as String);
    _rows(table).remove(row);
    return null;
  }

  String joinCompany(Json p) {
    final code = (p['p_code'] as String).trim();
    final link = _rows('company_invite_links').where((row) => row['code'] == code).firstOrNull;
    final expires = link == null ? null : DateTime.tryParse('${link['expires_at']}');
    if (link == null || (expires != null && !expires.isAfter(DateTime.now()))) {
      throw const WorkspaceException('This invite code is invalid or has expired.');
    }
    final companyId = link['company_id'] as String;
    if (_role(companyId) == null) {
      _rows('company_members').add({'company_id': companyId, 'user_id': actor, 'role': link['role'], 'job_title': ''});
      link['uses'] = ((link['uses'] as num?) ?? 0) + 1;
    }
    return companyId;
  }

  Json _companyMember(String companyId, String userId) =>
      _rows('company_members')
          .where((row) => row['company_id'] == companyId && row['user_id'] == userId)
          .firstOrNull ??
      (throw const WorkspaceException('This person is no longer in the company.'));

  String? updateCompanyMember(Json p) {
    final companyId = p['p_company_id'] as String;
    final userId = p['p_user_id'] as String;
    final patch = p['p_patch'] as Json;
    final member = _companyMember(companyId, userId);
    final caller = _role(companyId);
    final target = CompanyRole.fromKey(member['role'] as String?);
    final self = userId == actor;
    if (!self && (caller == CompanyRole.member || (caller == CompanyRole.admin && target != CompanyRole.member))) {
      throw const WorkspaceException('Company role does not allow this action.');
    }
    if (patch.containsKey('role')) {
      if (caller != CompanyRole.owner || target == CompanyRole.owner) {
        throw const WorkspaceException('Only the company owner can change roles.');
      }
      _checkGrantable(companyId, CompanyRole.fromKey(patch['role'] as String?));
    }
    member.addAll(patch);
    return null;
  }

  String? removeCompanyMember(Json p) {
    final companyId = p['p_company_id'] as String;
    final userId = p['p_user_id'] as String;
    final member = _companyMember(companyId, userId);
    final caller = _role(companyId);
    final target = CompanyRole.fromKey(member['role'] as String?);
    if (target == CompanyRole.owner) {
      throw const WorkspaceException('The company owner must stay in the company.');
    }
    if (userId != actor &&
        !(caller == CompanyRole.owner || (caller == CompanyRole.admin && target == CompanyRole.member))) {
      throw const WorkspaceException('Company role does not allow this action.');
    }
    final projectIds = _rows('projects')
        .where((row) => row['company_id'] == companyId && row['owner_id'] != userId)
        .map((row) => row['id'])
        .toSet();
    _rows('project_members').removeWhere((row) => row['user_id'] == userId && projectIds.contains(row['project_id']));
    _rows('company_members').remove(member);
    return null;
  }

  String? setProjectCompany(Json p) {
    final project = _byId('projects', p['p_project_id'] as String);
    final companyId = p['p_company_id'] as String?;
    if (project['owner_id'] != actor) {
      throw const WorkspaceException('Only the project owner can change this.');
    }
    if (companyId != null && _role(companyId) == null) {
      throw const WorkspaceException('Join the company before adding projects to it.');
    }
    final branchId = p['p_branch_id'] as String?;
    final departmentId = p['p_department_id'] as String?;
    if ((branchId != null && _byId('branches', branchId)['company_id'] != companyId) ||
        (departmentId != null && _byId('departments', departmentId)['company_id'] != companyId)) {
      throw const WorkspaceException('Choose a branch or department in this company.');
    }
    project
      ..['company_id'] = companyId
      ..['branch_id'] = companyId == null ? null : branchId
      ..['department_id'] = companyId == null ? null : departmentId;
    return null;
  }

  String addProjectMember(Json p) {
    final projectId = p['p_project_id'] as String;
    final userId = p['p_user_id'] as String;
    final project = _byId('projects', projectId);
    final companyId = project['company_id'] as String?;
    if (companyId == null || !_rows('company_members').any((row) => row['company_id'] == companyId && row['user_id'] == userId)) {
      throw const WorkspaceException("Only people in this project's company can be added.");
    }
    final members = _rows('project_members');
    final role = p['p_role'] as String? ?? 'member';
    final existing = members.where((row) => row['project_id'] == projectId && row['user_id'] == userId).firstOrNull;
    if (existing == null) {
      members.add({'project_id': projectId, 'user_id': userId, 'role': role});
    } else if (existing['role'] != 'owner') {
      existing['role'] = role;
    }
    return 'added';
  }

  // Labels ------------------------------------------------------------------

  void _uniqueLabel(String projectId, String name, [String? exceptId]) {
    if (_rows('labels').any((row) => row['project_id'] == projectId && row['id'] != exceptId &&
        (row['name'] as String).toLowerCase() == name.trim().toLowerCase())) {
      throw const WorkspaceException('A label with this name already exists in this project.');
    }
  }

  String addLabel(String id, Json p) {
    final projectId = p['p_project_id'] as String;
    _byId('projects', projectId);
    _uniqueLabel(projectId, p['p_name'] as String);
    _rows('labels').add({'id': id, 'project_id': projectId, 'name': (p['p_name'] as String).trim(), 'color': p['p_color']});
    return id;
  }

  String? updateLabel(Json p) {
    final label = _byId('labels', p['p_id'] as String);
    _uniqueLabel(label['project_id'] as String, p['p_name'] as String, label['id'] as String);
    label..['name'] = (p['p_name'] as String).trim()..['color'] = p['p_color'];
    return null;
  }

  String? deleteLabel(String id) {
    _rows('labels').remove(_byId('labels', id));
    _rows('task_labels').removeWhere((link) => link['label_id'] == id);
    return null;
  }

  String? setTaskLabels(Json p) {
    final task = _byId('tasks', p['p_task_id'] as String);
    final wanted = (p['p_label_ids'] as List<dynamic>).cast<String>().toSet();
    for (final id in wanted) {
      if (_byId('labels', id)['project_id'] != task['project_id']) {
        throw const WorkspaceException('Choose labels from this project.');
      }
    }
    final had = _rows('task_labels').where((link) => link['task_id'] == task['id']).map((link) => link['label_id'] as String).toSet();
    String name(String labelId) => _byId('labels', labelId)['name'] as String;
    for (final added in wanted.difference(had)) {
      _log(task['id'] as String, 'labeled', {'label': name(added)});
    }
    for (final removed in had.difference(wanted)) {
      _log(task['id'] as String, 'unlabeled', {'label': name(removed)});
    }
    _rows('task_labels').removeWhere((link) => link['task_id'] == task['id']);
    _rows('task_labels').addAll([
      for (final id in wanted) {'project_id': task['project_id'], 'task_id': task['id'], 'label_id': id},
    ]);
    return null;
  }

  // Activity and recurrence ---------------------------------------------------

  void _log(String taskId, String kind, [Json detail = const {}]) {
    _rows('task_activity').add({
      'task_id': taskId,
      'actor_id': actor,
      'kind': kind,
      'detail': detail,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Completing a recurring task creates the next one, as the database does.
  void _repeat(Json task) {
    final rule = Recurrence.fromKey(task['recurrence'] as String?);
    if (rule == null || task['parent_task_id'] != null) return;
    final today = calendarDay(DateTime.now());
    var due = rule.next(parseDate(task['due_date'] as String?) ?? today);
    while (due.isBefore(today)) {
      due = rule.next(due);
    }
    final id = 'local-${DateTime.now().microsecondsSinceEpoch}-repeat';
    final siblings = _rows('tasks').where((row) => row['section_id'] == task['section_id']);
    _rows('tasks').add({
      ...task,
      'id': id,
      'status': 'todo',
      'completed_at': null,
      'due_date': dateKey(due),
      'position': nextPosition(siblings),
    });
    _rows('task_labels').addAll([
      for (final link in _rows('task_labels').where((link) => link['task_id'] == task['id']).toList())
        {...link, 'task_id': id},
    ]);
    task['recurrence'] = null;
    _log(id, 'created');
    _log(task['id'] as String, 'repeated', {'next_task_id': id, 'due': dateKey(due)});
  }

  // Access, files, and review -----------------------------------------------

  /// A person's role in a project, including "member" through the project's company.
  String? _roleOf(String projectId, String userId) {
    final own = _rows('project_members')
        .where((row) => row['project_id'] == projectId && row['user_id'] == userId)
        .firstOrNull;
    if (own != null) return own['role'] as String? ?? 'member';
    final companyId = _byId('projects', projectId)['company_id'];
    final inCompany = companyId != null &&
        _rows('company_members').any((row) => row['company_id'] == companyId && row['user_id'] == userId);
    return inCompany ? 'member' : null;
  }

  bool _isOwner(String projectId) => _byId('projects', projectId)['owner_id'] == actor;

  void _requireEdit(String projectId) {
    final role = _roleOf(projectId, actor);
    if (role == null) throw const WorkspaceException('Project access required.');
    if (role == 'viewer') throw const WorkspaceException('Viewers can comment but not change tasks.');
  }

  String? setProjectRole(Json p) {
    final projectId = p['p_project_id'] as String;
    final userId = p['p_user_id'] as String;
    if (!_isOwner(projectId)) throw const WorkspaceException('Project role does not allow this action.');
    if (_byId('projects', projectId)['owner_id'] == userId) {
      throw const WorkspaceException('The project owner must stay in the project.');
    }
    final member = _rows('project_members')
        .where((row) => row['project_id'] == projectId && row['user_id'] == userId)
        .firstOrNull;
    if (member == null) throw const WorkspaceException('This person is not in the project.');
    member['role'] = p['p_role'];
    if (p['p_role'] == 'viewer') {
      for (final task in _rows('tasks').where((row) => row['project_id'] == projectId && row['assignee_id'] == userId)) {
        task..['assignee_id'] = null..['assigned_by'] = null;
      }
    }
    return null;
  }

  String addFile(String id, Json p) {
    final task = _byId('tasks', p['p_task_id'] as String);
    _requireEdit(task['project_id'] as String);
    if (p['p_kind'] == 'submission' && task['assignee_id'] != actor) {
      throw const WorkspaceException('Only the assignee can submit completed work.');
    }
    _rows('task_files').add({
      'id': id,
      'project_id': task['project_id'],
      'task_id': task['id'],
      'kind': p['p_kind'],
      'name': p['p_name'],
      'path': p['p_path'],
      'size_bytes': p['p_size'],
      'mime_type': p['p_mime'],
      'uploaded_by': actor,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _log(task['id'] as String, 'file_added', {'name': p['p_name'], 'kind': p['p_kind']});
    return id;
  }

  String? deleteFile(String id) {
    final file = _byId('task_files', id);
    _rows('task_files').remove(file);
    _log(file['task_id'] as String, 'file_removed', {'name': file['name'], 'kind': file['kind']});
    return file['path'] as String;
  }

  String? submitTask(Json p) {
    final task = _byId('tasks', p['p_id'] as String);
    if (task['assignee_id'] != actor) throw const WorkspaceException('Only the assignee can submit this task.');
    if (task['status'] == 'in_review' || task['status'] == 'done') {
      throw const WorkspaceException('This task is already submitted.');
    }
    if (task['requires_submission'] == true &&
        !_rows('task_files').any((file) => file['task_id'] == task['id'] && file['kind'] == 'submission')) {
      throw const WorkspaceException('Upload your completed file before submitting.');
    }
    task['status'] = 'in_review';
    final note = (p['p_note'] as String? ?? '').trim();
    if (note.isNotEmpty) addComment('local-${DateTime.now().microsecondsSinceEpoch}-note', {'p_id': task['id'], 'p_body': note});
    _log(task['id'] as String, 'submitted');
    return null;
  }

  String? reviewTask(Json p) {
    final task = _byId('tasks', p['p_id'] as String);
    if (task['assigned_by'] != actor && !_isOwner(task['project_id'] as String)) {
      throw const WorkspaceException('Only the person who assigned this task can review it.');
    }
    if (task['status'] != 'in_review') throw const WorkspaceException('This task is not waiting for review.');
    final approve = p['p_approve'] as bool;
    final note = (p['p_note'] as String? ?? '').trim();
    if (!approve && note.isEmpty) throw const WorkspaceException('Say what needs to change.');
    task['status'] = approve ? 'done' : 'in_progress';
    task['completed_at'] = approve ? DateTime.now().toUtc().toIso8601String() : null;
    if (note.isNotEmpty) addComment('local-${DateTime.now().microsecondsSinceEpoch}-note', {'p_id': task['id'], 'p_body': note});
    _log(task['id'] as String, approve ? 'approved' : 'returned');
    if (approve) _repeat(task);
    return null;
  }
}
