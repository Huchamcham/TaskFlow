typedef Json = Map<String, dynamic>;

enum TaskStatus {
  todo('To do', 'todo'),
  inProgress('In progress', 'in_progress'),
  inReview('In review', 'in_review'),
  done('Done', 'done');

  const TaskStatus(this.label, this.key);

  final String label;
  final String key;

  static TaskStatus fromKey(String key) =>
      values.firstWhere((status) => status.key == key);
}

enum Recurrence {
  daily('Every day'),
  weekdays('Every weekday'),
  weekly('Every week'),
  monthly('Every month'),
  yearly('Every year');

  const Recurrence(this.label);
  final String label;

  static Recurrence? fromKey(String? key) => values.where((rule) => rule.name == key).firstOrNull;

  /// The next due date after [from], matching the database's rules.
  DateTime next(DateTime from) {
    var date = switch (this) {
      Recurrence.daily || Recurrence.weekdays => DateTime(from.year, from.month, from.day + 1),
      Recurrence.weekly => DateTime(from.year, from.month, from.day + 7),
      Recurrence.monthly => _addMonths(from, 1),
      Recurrence.yearly => _addMonths(from, 12),
    };
    if (this == Recurrence.weekdays) {
      while (date.weekday > DateTime.friday) {
        date = DateTime(date.year, date.month, date.day + 1);
      }
    }
    return date;
  }

  static DateTime _addMonths(DateTime from, int months) {
    final first = DateTime(from.year, from.month + months, 1);
    final lastDay = DateTime(first.year, first.month + 1, 0).day;
    return DateTime(first.year, first.month, from.day > lastDay ? lastDay : from.day);
  }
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
    this.companyId,
    this.branchId,
    this.departmentId,
    this.dueDate,
  });

  factory Project.fromJson(Json json) => Project(
    id: json['id'] as String,
    name: json['name'] as String,
    description: json['description'] as String? ?? '',
    ownerId: json['owner_id'] as String,
    archived: json['is_archived'] as bool,
    createdAt: DateTime.parse(json['created_at'] as String),
    companyId: json['company_id'] as String?,
    branchId: json['branch_id'] as String?,
    departmentId: json['department_id'] as String?,
    dueDate: parseDate(json['due_date'] as String?),
  );

  final String id;
  final String name;
  final String description;
  final String ownerId;
  final DateTime? dueDate;
  final bool archived;
  final DateTime createdAt;
  final String? companyId;
  final String? branchId;
  final String? departmentId;
}

enum ProjectRole {
  owner('Owner'),
  member('Member'),
  viewer('Viewer');

  const ProjectRole(this.label);
  final String label;

  bool get canEdit => this != ProjectRole.viewer;

  static ProjectRole fromKey(String? key) =>
      values.where((role) => role.name == key).firstOrNull ?? ProjectRole.member;
}

class Membership {
  const Membership(this.projectId, this.userId, {this.role = ProjectRole.member});

  factory Membership.fromJson(Json json) => Membership(
    json['project_id'] as String,
    json['user_id'] as String,
    role: ProjectRole.fromKey(json['role'] as String?),
  );

  final String projectId;
  final String userId;
  final ProjectRole role;

  bool get isOwner => role == ProjectRole.owner;
}

enum FileKind {
  brief('Files from the assigner'),
  submission('Completed work');

  const FileKind(this.label);
  final String label;
}

class TaskFile {
  const TaskFile({
    required this.id,
    required this.taskId,
    required this.kind,
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.mimeType,
    required this.createdAt,
    this.uploadedBy,
  });

  factory TaskFile.fromJson(Json json) => TaskFile(
    id: json['id'] as String,
    taskId: json['task_id'] as String,
    kind: json['kind'] == 'submission' ? FileKind.submission : FileKind.brief,
    name: json['name'] as String,
    path: json['path'] as String,
    sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
    mimeType: json['mime_type'] as String? ?? 'application/octet-stream',
    createdAt: DateTime.parse(json['created_at'] as String),
    uploadedBy: json['uploaded_by'] as String?,
  );

  final String id;
  final String taskId;
  final FileKind kind;
  final String name;
  final String path;
  final int sizeBytes;
  final String mimeType;
  final DateTime createdAt;
  final String? uploadedBy;

  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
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
    this.recurrence,
    this.assignedBy,
    this.requiresSubmission = false,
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
    recurrence: Recurrence.fromKey(json['recurrence'] as String?),
    assignedBy: json['assigned_by'] as String?,
    requiresSubmission: json['requires_submission'] as bool? ?? false,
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
  final Recurrence? recurrence;

  /// Who assigned the task, when it is assigned.
  final String? assignedBy;

  /// Whether the assignee must upload a file before submitting.
  final bool requiresSubmission;

  /// A task assigned by someone else is submitted for review before it is done.
  bool get needsReview => assigneeId != null && assignedBy != null && assigneeId != assignedBy;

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
      recurrence: patch.containsKey('recurrence') ? Recurrence.fromKey(patch['recurrence'] as String?) : recurrence,
      assignedBy: assignedBy,
      requiresSubmission: patch['requires_submission'] as bool? ?? requiresSubmission,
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
    recurrence: recurrence,
    assignedBy: assignedBy,
    requiresSubmission: requiresSubmission,
  );
}

/// One entry in a task's history.
class ActivityEntry {
  const ActivityEntry({
    required this.kind, required this.time, this.actorId, this.detail = const {},
  });

  factory ActivityEntry.fromJson(Json json) => ActivityEntry(
    kind: json['kind'] as String,
    time: DateTime.parse(json['created_at'] as String),
    actorId: json['actor_id'] as String?,
    detail: (json['detail'] as Json?) ?? const {},
  );

  final String kind;
  final DateTime time;
  final String? actorId;
  final Json detail;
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

enum CompanyRole {
  owner('Owner'),
  admin('Admin'),
  member('Member');

  const CompanyRole(this.label);

  final String label;

  bool get canManage => this != CompanyRole.member;

  static CompanyRole fromKey(String? key) =>
      values.where((role) => role.name == key).firstOrNull ?? CompanyRole.member;
}

class Company {
  const Company({required this.id, required this.name, required this.ownerId, required this.createdAt});

  factory Company.fromJson(Json json) => Company(
    id: json['id'] as String,
    name: json['name'] as String,
    ownerId: json['owner_id'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  final String id;
  final String name;
  final String ownerId;
  final DateTime createdAt;
}

class Branch {
  const Branch(this.id, this.companyId, this.name, this.location);

  factory Branch.fromJson(Json json) => Branch(
    json['id'] as String,
    json['company_id'] as String,
    json['name'] as String,
    json['location'] as String? ?? '',
  );

  final String id;
  final String companyId;
  final String name;
  final String location;
}

class Department {
  const Department(this.id, this.companyId, this.name);

  factory Department.fromJson(Json json) => Department(
    json['id'] as String,
    json['company_id'] as String,
    json['name'] as String,
  );

  final String id;
  final String companyId;
  final String name;
}

class CompanyMember {
  const CompanyMember({
    required this.companyId,
    required this.userId,
    required this.role,
    this.branchId,
    this.departmentId,
    this.jobTitle = '',
  });

  factory CompanyMember.fromJson(Json json) => CompanyMember(
    companyId: json['company_id'] as String,
    userId: json['user_id'] as String,
    role: CompanyRole.fromKey(json['role'] as String?),
    branchId: json['branch_id'] as String?,
    departmentId: json['department_id'] as String?,
    jobTitle: json['job_title'] as String? ?? '',
  );

  final String companyId;
  final String userId;
  final CompanyRole role;
  final String? branchId;
  final String? departmentId;
  final String jobTitle;
}

class CompanyInvite {
  const CompanyInvite(this.id, this.companyId, this.email, this.role);

  factory CompanyInvite.fromJson(Json json) => CompanyInvite(
    json['id'] as String,
    json['company_id'] as String,
    json['email'] as String,
    CompanyRole.fromKey(json['role'] as String?),
  );

  final String id;
  final String companyId;
  final String email;
  final CompanyRole role;
}

class CompanyLink {
  const CompanyLink({
    required this.id,
    required this.companyId,
    required this.code,
    required this.role,
    this.expiresAt,
    this.uses = 0,
  });

  factory CompanyLink.fromJson(Json json) => CompanyLink(
    id: json['id'] as String,
    companyId: json['company_id'] as String,
    code: json['code'] as String,
    role: CompanyRole.fromKey(json['role'] as String?),
    expiresAt: json['expires_at'] == null ? null : DateTime.parse(json['expires_at'] as String),
    uses: (json['uses'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String companyId;
  final String code;
  final CompanyRole role;
  final DateTime? expiresAt;
  final int uses;

  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);
}

enum LabelColor { red, orange, yellow, green, teal, blue, purple, pink, grey;
  static LabelColor fromKey(String? key) =>
      values.where((color) => color.name == key).firstOrNull ?? LabelColor.blue;
}

class Label {
  const Label(this.id, this.projectId, this.name, this.color);

  factory Label.fromJson(Json json) => Label(
    json['id'] as String,
    json['project_id'] as String,
    json['name'] as String,
    LabelColor.fromKey(json['color'] as String?),
  );

  final String id;
  final String projectId;
  final String name;
  final LabelColor color;
}

class TaskLabel {
  const TaskLabel(this.taskId, this.labelId);

  factory TaskLabel.fromJson(Json json) => TaskLabel(json['task_id'] as String, json['label_id'] as String);

  final String taskId;
  final String labelId;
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
    this.companies = const [],
    this.branches = const [],
    this.departments = const [],
    this.companyMembers = const [],
    this.companyInvites = const [],
    this.companyLinks = const [],
    this.labels = const [],
    this.taskLabels = const [],
    this.files = const [],
  });

  factory Workspace.fromJson(Json json) => Workspace(
    people: rows(json, 'profiles', Person.fromJson),
    projects: rows(json, 'projects', Project.fromJson),
    memberships: rows(json, 'project_members', Membership.fromJson),
    sections: rows(json, 'sections', Section.fromJson),
    tasks: rows(json, 'tasks', Task.fromJson),
    comments: rows(json, 'comments', TaskComment.fromJson),
    invites: rows(json, 'project_invites', ProjectInvite.fromJson),
    companies: rows(json, 'companies', Company.fromJson),
    branches: rows(json, 'branches', Branch.fromJson),
    departments: rows(json, 'departments', Department.fromJson),
    companyMembers: rows(json, 'company_members', CompanyMember.fromJson),
    companyInvites: rows(json, 'company_invites', CompanyInvite.fromJson),
    companyLinks: rows(json, 'company_invite_links', CompanyLink.fromJson),
    labels: rows(json, 'labels', Label.fromJson),
    taskLabels: rows(json, 'task_labels', TaskLabel.fromJson),
    files: rows(json, 'task_files', TaskFile.fromJson),
  );

  final List<Person> people;
  final List<Project> projects;
  final List<Membership> memberships;
  final List<Section> sections;
  final List<Task> tasks;
  final List<TaskComment> comments;
  final List<ProjectInvite> invites;
  final List<Company> companies;
  final List<Branch> branches;
  final List<Department> departments;
  final List<CompanyMember> companyMembers;
  final List<CompanyInvite> companyInvites;
  final List<CompanyLink> companyLinks;
  final List<Label> labels;
  final List<TaskLabel> taskLabels;
  final List<TaskFile> files;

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
      if (a.role != b.role) return a.role.index.compareTo(b.role.index);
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
    companies: companies,
    branches: branches,
    departments: departments,
    companyMembers: companyMembers,
    companyInvites: companyInvites,
    companyLinks: companyLinks,
    labels: labels,
    taskLabels: taskLabels,
    files: files,
  );

  /// A person's role in a project: their own membership, or "member" through the project's company.
  ProjectRole? projectRole(String projectId, String? userId) {
    if (userId == null) return null;
    final own = memberships.where((member) => member.projectId == projectId && member.userId == userId).firstOrNull;
    if (own != null) return own.role;
    final companyId = project(projectId)?.companyId;
    if (companyId != null && companyMember(companyId, userId) != null) return ProjectRole.member;
    return null;
  }

  bool canEdit(String projectId, String? userId) => projectRole(projectId, userId)?.canEdit ?? false;

  /// People a task in this project can be assigned to: owners and members, plus company colleagues.
  List<Person> assignablePeople(String projectId) {
    final ids = <String>{
      for (final member in memberships)
        if (member.projectId == projectId && member.role.canEdit) member.userId,
    };
    final companyId = project(projectId)?.companyId;
    if (companyId != null) {
      final viewers = {
        for (final member in memberships)
          if (member.projectId == projectId && member.role == ProjectRole.viewer) member.userId,
      };
      ids.addAll(membersOfCompany(companyId).map((member) => member.userId).where((id) => !viewers.contains(id)));
    }
    return ids.map(person).nonNulls.toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
  }

  List<TaskFile> taskFiles(String taskId, FileKind kind) => files
      .where((file) => file.taskId == taskId && file.kind == kind)
      .toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  List<Label> projectLabels(String projectId) => labels
      .where((label) => label.projectId == projectId)
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<Label> labelsOfTask(String taskId) {
    final ids = taskLabels.where((link) => link.taskId == taskId).map((link) => link.labelId).toSet();
    return labels.where((label) => ids.contains(label.id)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Company? company(String? id) => companies.where((item) => item.id == id).firstOrNull;
  Branch? branch(String? id) => branches.where((item) => item.id == id).firstOrNull;
  Department? department(String? id) => departments.where((item) => item.id == id).firstOrNull;

  List<Company> companiesByName() => companies.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  CompanyMember? companyMember(String companyId, String? userId) => companyMembers
      .where((member) => member.companyId == companyId && member.userId == userId)
      .firstOrNull;

  CompanyRole? companyRole(String companyId, String? userId) => companyMember(companyId, userId)?.role;

  List<CompanyMember> membersOfCompany(String companyId) => companyMembers
      .where((member) => member.companyId == companyId)
      .toList()
    ..sort((a, b) {
      final byRole = a.role.index.compareTo(b.role.index);
      if (byRole != 0) return byRole;
      final aName = person(a.userId)?.displayName ?? '';
      final bName = person(b.userId)?.displayName ?? '';
      return aName.toLowerCase().compareTo(bName.toLowerCase());
    });

  List<Branch> companyBranches(String companyId) => branches
      .where((branch) => branch.companyId == companyId)
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<Department> companyDepartments(String companyId) => departments
      .where((department) => department.companyId == companyId)
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<Project> companyProjects(String companyId) => projects
      .where((project) => project.companyId == companyId)
      .toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  /// The company, branch, and department a project belongs to, for display.
  String? projectPlacement(Project project) {
    final company = this.company(project.companyId);
    if (company == null) return null;
    return [
      company.name,
      if (branch(project.branchId) case final branch?) branch.name,
      if (department(project.departmentId) case final department?) department.name,
    ].join(' · ');
  }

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
