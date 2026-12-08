typedef Json = Map<String, dynamic>;

enum TaskStatus {
  todo('To do', 'todo'),
  inProgress('In progress', 'in_progress'),
  done('Done', 'done');

  const TaskStatus(this.label, this.key);

  final String label;
  final String key;

  static TaskStatus fromKey(String key) =>
      values.firstWhere((status) => status.key == key);
}

enum Priority {
  low('Low'),
  medium('Medium'),
  high('High');

  const Priority(this.label);

  final String label;
}

class Person {
  const Person({required this.id, required this.name, this.avatarUrl});

  factory Person.fromJson(Json json) => Person(
    id: json['id'] as String,
    name: json['full_name'] as String? ?? '',
    avatarUrl: json['avatar_url'] as String?,
  );

  final String id;
  final String name;
  final String? avatarUrl;

  String get displayName => name.trim().isEmpty ? 'Teammate' : name.trim();

  String get initials => displayName
      .trim()
      .split(RegExp(r'\s+'))
      .take(2)
      .map((word) => String.fromCharCode(word.runes.first).toUpperCase())
      .join();
}

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.description,
    required this.ownerId,
    required this.archived,
    required this.createdAt,
  });

  factory Project.fromJson(Json json) => Project(
    id: json['id'] as String,
    name: json['name'] as String,
    description: json['description'] as String? ?? '',
    ownerId: json['owner_id'] as String,
    archived: json['is_archived'] as bool,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  final String id;
  final String name;
  final String description;
  final String ownerId;
  final bool archived;
  final DateTime createdAt;
}

class Membership {
  const Membership(this.projectId, this.userId, {required this.isOwner});

  factory Membership.fromJson(Json json) => Membership(
    json['project_id'] as String,
    json['user_id'] as String,
    isOwner: json['role'] == 'owner',
  );

  final String projectId;
  final String userId;
  final bool isOwner;
}

class Section {
  const Section(this.id, this.projectId, this.name, this.position);

  factory Section.fromJson(Json json) => Section(
    json['id'] as String,
    json['project_id'] as String,
    json['name'] as String,
    (json['position'] as num).toDouble(),
  );

  final String id;
  final String projectId;
  final String name;
  final double position;
}

class Task {
  const Task({
    required this.id,
    required this.projectId,
    required this.sectionId,
    required this.parentId,
    required this.title,
    required this.description,
    required this.assigneeId,
    required this.dueDate,
    required this.priority,
    required this.status,
    required this.position,
    required this.completedAt,
  });

  factory Task.fromJson(Json json) => Task(
    id: json['id'] as String,
    projectId: json['project_id'] as String,
    sectionId: json['section_id'] as String?,
    parentId: json['parent_task_id'] as String?,
    title: json['title'] as String,
    description: json['description'] as String? ?? '',
    assigneeId: json['assignee_id'] as String?,
    dueDate: parseDate(json['due_date'] as String?),
    priority: Priority.values.byName(json['priority'] as String),
    status: TaskStatus.fromKey(json['status'] as String),
    position: (json['position'] as num).toDouble(),
    completedAt: parseDate(json['completed_at'] as String?),
  );

  final String id;
  final String projectId;
  final String? sectionId;
  final String? parentId;
  final String title;
  final String description;
  final String? assigneeId;
  final DateTime? dueDate;
  final Priority priority;
  final TaskStatus status;
  final double position;
  final DateTime? completedAt;

  bool get isDone => status == TaskStatus.done;

  Task withEdits(Json patch) {
    final nextStatus = TaskStatus.fromKey(patch['status'] as String? ?? status.key);
    return Task(
      id: id,
      projectId: projectId,
      sectionId: sectionId,
      parentId: parentId,
      title: patch['title'] as String? ?? title,
      description: patch['description'] as String? ?? description,
      assigneeId: patch.containsKey('assignee_id') ? patch['assignee_id'] as String? : assigneeId,
      dueDate: patch.containsKey('due_date') ? parseDate(patch['due_date'] as String?) : dueDate,
      priority: Priority.values.byName(patch['priority'] as String? ?? priority.name),
      status: nextStatus,
      position: position,
      completedAt: nextStatus == TaskStatus.done ? completedAt ?? DateTime.now() : null,
    );
  }

  Task moveTo(String destinationId, double newPosition) => _copy(
    sectionId: destinationId,
    position: newPosition,
    status: status,
    completedAt: completedAt,
  );

  Task withStatus(TaskStatus newStatus) => _copy(
    sectionId: sectionId,
    position: position,
    status: newStatus,
    completedAt: newStatus == TaskStatus.done
        ? completedAt ?? DateTime.now()
        : null,
  );

  Task _copy({
    required String? sectionId,
    required double position,
    required TaskStatus status,
    required DateTime? completedAt,
  }) => Task(
    id: id,
    projectId: projectId,
    sectionId: sectionId,
    parentId: parentId,
    title: title,
    description: description,
    assigneeId: assigneeId,
    dueDate: dueDate,
    priority: priority,
    status: status,
    position: position,
    completedAt: completedAt,
  );
}

class TaskComment {
  const TaskComment(this.id, this.taskId, this.authorId, this.body, this.time, {this.mentionIds = const []});

  factory TaskComment.fromJson(Json json) => TaskComment(
    json['id'] as String,
    json['task_id'] as String,
    json['author_id'] as String?,
    json['body'] as String,
    DateTime.parse(json['created_at'] as String),
    mentionIds: List.unmodifiable((json['mention_ids'] as List<dynamic>? ?? []).whereType<String>()),
  );

  final String id;
  final String taskId;
  final String? authorId;
  final String body;
  final DateTime time;
  final List<String> mentionIds;
}

class ProjectInvite {
  const ProjectInvite(this.id, this.projectId, this.email);

  factory ProjectInvite.fromJson(Json json) => ProjectInvite(
    json['id'] as String,
    json['project_id'] as String,
    json['email'] as String,
  );

  final String id;
  final String projectId;
  final String email;
}

class Workspace {
  const Workspace({
    this.people = const [],
    this.projects = const [],
    this.memberships = const [],
    this.sections = const [],
    this.tasks = const [],
    this.comments = const [],
    this.invites = const [],
  });

  factory Workspace.fromJson(Json json) => Workspace(
    people: rows(json, 'profiles', Person.fromJson),
    projects: rows(json, 'projects', Project.fromJson),
    memberships: rows(json, 'project_members', Membership.fromJson),
    sections: rows(json, 'sections', Section.fromJson),
    tasks: rows(json, 'tasks', Task.fromJson),
    comments: rows(json, 'comments', TaskComment.fromJson),
    invites: rows(json, 'project_invites', ProjectInvite.fromJson),
  );

  final List<Person> people;
  final List<Project> projects;
  final List<Membership> memberships;
  final List<Section> sections;
  final List<Task> tasks;
  final List<TaskComment> comments;
  final List<ProjectInvite> invites;

  Person? person(String? id) => people.where((item) => item.id == id).firstOrNull;
  Project? project(String id) => projects.where((item) => item.id == id).firstOrNull;
  Task? task(String id) => tasks.where((item) => item.id == id).firstOrNull;

  List<Project> projectsByDate({required bool archived}) => projects
      .where((project) => project.archived == archived)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<Section> projectSections(String projectId) => sections
      .where((section) => section.projectId == projectId)
      .toList()
    ..sort((a, b) => comparePosition(a.position, a.id, b.position, b.id));

  List<Membership> projectMembers(String projectId) => memberships
      .where((member) => member.projectId == projectId)
      .toList()
    ..sort((a, b) {
      if (a.isOwner != b.isOwner) return a.isOwner ? -1 : 1;
      final aName = person(a.userId)?.displayName ?? '';
      final bName = person(b.userId)?.displayName ?? '';
      return aName.toLowerCase().compareTo(bName.toLowerCase());
    });

  List<Task> projectTasks(String projectId) => tasks
      .where((task) => task.projectId == projectId && task.parentId == null)
      .toList();

  List<Task> sectionTasks(String sectionId) => tasks
      .where((task) => task.sectionId == sectionId && task.parentId == null)
      .toList()
    ..sort(_compareTasks);

  List<Task> subtasks(String taskId) => tasks
      .where((task) => task.parentId == taskId)
      .toList()
    ..sort(_compareTasks);

  List<TaskComment> taskComments(String taskId) => comments
      .where((comment) => comment.taskId == taskId)
      .toList()
    ..sort((a, b) => a.time.compareTo(b.time));

  Workspace replacingTask(Task replacement) => Workspace(
    people: people,
    projects: projects,
    memberships: memberships,
    sections: sections,
    tasks: List.unmodifiable(
      tasks.map((task) => task.id == replacement.id ? replacement : task),
    ),
    comments: comments,
    invites: invites,
  );

  static int _compareTasks(Task a, Task b) =>
      comparePosition(a.position, a.id, b.position, b.id);
}

List<T> rows<T>(Json json, String key, T Function(Json) parse) =>
    List.unmodifiable((json[key] as List<dynamic>? ?? []).cast<Json>().map(parse));

int comparePosition(double a, String aId, double b, String bId) {
  final comparison = a.compareTo(b);
  return comparison == 0 ? aId.compareTo(bId) : comparison;
}

double positionBetween(double? before, double? after) {
  if (before == null) return after == null ? 1000 : after - 1000;
  if (after == null) return before + 1000;
  return before + (after - before) / 2;
}

DateTime? parseDate(String? date) => date == null ? null : DateTime.parse(date);

String dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

DateTime calendarDay(DateTime date) => DateTime(date.year, date.month, date.day);

bool validEmail(String email) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
    .hasMatch(email.trim());
