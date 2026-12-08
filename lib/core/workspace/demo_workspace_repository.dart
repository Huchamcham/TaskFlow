import 'dart:convert';

import '../../features/auth/auth_repository.dart';
import '../device_preferences.dart';
import 'demo_seed.dart';
import 'workspace.dart';
import 'workspace_repository.dart';

class DemoWorkspaceRepository implements WorkspaceRepository {
  DemoWorkspaceRepository(this._preferences)
    : _seed = jsonEncode(demoSeed(DateTime.now()));

  static const storageKey = 'taskflow.demo.workspace.v1';
  final DevicePreferences _preferences;
  final String _seed;
  int _sequence = 0;

  Future<Json> _load() async {
    final saved = await _preferences.read(storageKey);
    return jsonDecode(saved ?? _seed) as Json;
  }

  @override
  Future<Workspace> fetch() async => Workspace.fromJson(await _load());

  @override
  Stream<void> changes(String userId) => const Stream.empty();

  @override
  Future<String?> mutate(Operation operation, Json p) async {
    final data = _DemoData(await _load());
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
    };
    await _preferences.write(storageKey, jsonEncode(data.json));
    return result;
  }
}

class _DemoData {
  _DemoData(this.json);

  final Json json;

  List<Json> _rows(String table) => (json[table] as List<dynamic>).cast<Json>();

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
      'owner_id': demoUserId,
      'is_archived': false,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    _rows('project_members').add({
      'project_id': id, 'user_id': demoUserId, 'role': 'owner',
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
    for (final table in ['project_members', 'project_invites', 'sections', 'tasks']) {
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
    return id;
  }

  String? updateTask(Json p) {
    final task = _byId('tasks', p['p_id'] as String);
    final patch = p['p_patch'] as Json;
    final assignee = patch['assignee_id'];
    if (assignee != null && !_rows('project_members').any((member) =>
        member['project_id'] == task['project_id'] && member['user_id'] == assignee)) {
      throw const WorkspaceException('That person no longer belongs to this project.');
    }
    task.addAll(patch);
    task['completed_at'] = task['status'] == 'done'
        ? task['completed_at'] ?? DateTime.now().toUtc().toIso8601String()
        : null;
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
    task['section_id'] = destination['id'];
    task['position'] = positionBetween(lower(), upper());
    return null;
  }

  String? deleteTask(String id) {
    final ids = _rows('tasks')
        .where((task) => task['parent_task_id'] == id)
        .map((task) => task['id'])
        .toSet()..add(id);
    _rows('tasks').removeWhere((task) => ids.contains(task['id']));
    _rows('comments').removeWhere((comment) => ids.contains(comment['task_id']));
    return null;
  }

  String addComment(String id, Json p) {
    final taskId = p['p_id'] as String;
    _byId('tasks', taskId);
    _rows('comments').add({
      'id': id,
      'task_id': taskId,
      'author_id': demoUserId,
      'body': p['p_body'],
      'mention_ids': p['p_mention_ids'] ?? const <String>[],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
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
    if (comment['author_id'] != demoUserId) {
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
      rows.add({'project_id': projectId, 'user_id': person['id'], 'role': 'member'});
      return 'added';
    }
    final invites = _rows('project_invites');
    if (!invites.any((row) => row['project_id'] == projectId && row['email'] == email)) {
      invites.add({'id': id, 'project_id': projectId, 'email': email});
    }
    return 'pending';
  }

  String? removeMember(Json p) {
    final projectId = p['p_project_id'];
    final userId = p['p_user_id'];
    if (userId == demoUserId) {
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
    _byId('profiles', demoUserId).addAll({
      'full_name': p['p_name'],
      'avatar_url': p['p_avatar_url'],
    });
    return null;
  }

  double nextPosition(Iterable<Json> items) {
    final sorted = items.toList()..sort(_compareRows);
    return positionBetween(sorted.isEmpty ? null : _position(sorted.last), null);
  }
}
