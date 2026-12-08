import '../../core/workspace/workspace.dart';
import 'home_preferences.dart';

class HomeOverview {
  HomeOverview(this.workspace, this.accountId, this.preferences, this.now);

  final Workspace workspace;
  final String accountId;
  final HomePreferences preferences;
  final DateTime now;

  late final today = calendarDay(now);
  late final weekStart = DateTime(
    today.year,
    today.month,
    today.day - today.weekday + 1,
  );
  late final nextWeek = DateTime(
    weekStart.year,
    weekStart.month,
    weekStart.day + 7,
  );

  late final projects = _projectsByVisit();
  late final activeProjectIds = projects.map((project) => project.id).toSet();
  late final progressProject =
      projects
          .where((project) => project.id == preferences.progressProjectId)
          .firstOrNull ??
      projects.firstOrNull;

  late final _datedAssignments =
      workspace.tasks
          .where(
            (task) =>
                !task.isDone &&
                task.assigneeId == accountId &&
                task.dueDate != null &&
                activeProjectIds.contains(task.projectId),
          )
          .toList()
        ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));

  late final overdueCount = _datedAssignments
      .where((task) => task.dueDate!.isBefore(today))
      .length;
  late final dueTodayCount = _datedAssignments
      .where((task) => task.dueDate == today)
      .length;
  late final upcomingTasks = _datedAssignments
      .where((task) => task.dueDate!.isBefore(nextWeek))
      .take(4)
      .toList();

  /// Open tasks I gave to someone else, with work waiting for my review first.
  late final delegatedTasks = workspace.tasks
      .where((task) =>
          !task.isDone &&
          task.assignedBy == accountId &&
          task.assigneeId != null &&
          task.assigneeId != accountId &&
          activeProjectIds.contains(task.projectId))
      .toList()
    ..sort((a, b) {
      final aReview = a.status == TaskStatus.inReview, bReview = b.status == TaskStatus.inReview;
      if (aReview != bReview) return aReview ? -1 : 1;
      final aDue = a.dueDate, bDue = b.dueDate;
      if (aDue != null && bDue != null) return aDue.compareTo(bDue);
      if (aDue != null || bDue != null) return aDue == null ? 1 : -1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

  late final awaitingReviewCount =
      delegatedTasks.where((task) => task.status == TaskStatus.inReview).length;

  List<Project> _projectsByVisit() {
    final newest = workspace.projectsByDate(archived: false);
    final byId = {for (final project in newest) project.id: project};
    return [
      for (final id in preferences.recentProjects.toSet())
        if (byId.remove(id) case final Project project) project,
      ...byId.values,
    ];
  }

  List<Task> get recentTasks => preferences.recentTasks
      .map(workspace.task)
      .nonNulls
      .where((task) => activeProjectIds.contains(task.projectId))
      .take(4)
      .toList();

  List<({Task task, CommentDraft draft})> get draftComments {
    final entries = preferences.drafts.entries.toList()
      ..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    return [
      for (final entry in entries)
        if (!entry.value.isEmpty)
          if (workspace.task(entry.key) case final Task task)
            (task: task, draft: entry.value),
    ];
  }

  List<({Task task, TaskComment comment})> get mentions {
    final comments =
        workspace.comments
            .where((comment) => comment.mentionIds.contains(accountId))
            .toList()
          ..sort((a, b) => b.time.compareTo(a.time));
    return [
      for (final comment in comments)
        if (workspace.task(comment.taskId) case final Task task)
          (task: task, comment: comment),
    ];
  }

  ({int completed, int overdue, int due}) progress(Project project) {
    var completed = 0;
    var overdue = 0;
    var due = 0;
    for (final task in workspace.projectTasks(project.id)) {
      if (task.isDone) {
        final doneAt = task.completedAt?.toLocal();
        if (doneAt != null &&
            !doneAt.isBefore(weekStart) &&
            doneAt.isBefore(nextWeek)) {
          completed++;
        }
      } else if (task.dueDate case final DateTime date) {
        if (date.isBefore(today)) {
          overdue++;
        } else if (date.isBefore(nextWeek)) {
          due++;
        }
      }
    }
    return (completed: completed, overdue: overdue, due: due);
  }
}
