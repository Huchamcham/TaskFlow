import '../../core/workspace/workspace.dart';

/// Numbers behind the Insights dashboard. Subtasks count as part of their parent task,
/// so only top-level tasks are counted.
class Insights {
  const Insights({
    required this.open, required this.overdue, required this.inReview, required this.doneThisWeek,
    required this.byStatus, required this.weeks, required this.people, required this.projects,
  });

  final int open;
  final int overdue;
  final int inReview;
  final int doneThisWeek;
  final Map<TaskStatus, int> byStatus;
  final List<WeekCount> weeks;
  final List<PersonLoad> people;
  final List<ProjectProgress> projects;

  int get total => byStatus.values.fold(0, (sum, count) => sum + count);
}

class WeekCount {
  const WeekCount(this.start, this.done);
  final DateTime start;
  final int done;
}

/// Open tasks assigned to one person, and how many of them are overdue.
class PersonLoad {
  const PersonLoad({required this.personId, required this.name, required this.open, required this.overdue});
  final String? personId;
  final String name;
  final int open;
  final int overdue;
}

class ProjectProgress {
  const ProjectProgress({required this.project, required this.done, required this.total});
  final Project project;
  final int done;
  final int total;
  double get share => total == 0 ? 0 : done / total;
}

DateTime weekStartOf(DateTime day) => DateTime(day.year, day.month, day.day - day.weekday + 1);

/// Insights for one project, or for every active project when [projectId] is null.
Insights computeInsights(Workspace workspace, {String? projectId, required DateTime now, int weekCount = 8}) {
  final projects = [
    for (final project in workspace.projects)
      if (projectId == null ? !project.archived : project.id == projectId) project,
  ];
  final ids = {for (final project in projects) project.id};
  final tasks = [
    for (final task in workspace.tasks)
      if (task.parentId == null && ids.contains(task.projectId)) task,
  ];
  final today = DateTime(now.year, now.month, now.day);
  bool isOverdue(Task task) =>
      task.status != TaskStatus.done && task.dueDate != null && task.dueDate!.isBefore(today);

  final byStatus = {for (final status in TaskStatus.values) status: 0};
  for (final task in tasks) {
    byStatus[task.status] = byStatus[task.status]! + 1;
  }

  final thisWeek = weekStartOf(today);
  final weeks = [
    for (var i = weekCount - 1; i >= 0; i--)
      DateTime(thisWeek.year, thisWeek.month, thisWeek.day - 7 * i),
  ];
  final done = {for (final week in weeks) week: 0};
  for (final task in tasks) {
    final completed = task.completedAt;
    if (task.status != TaskStatus.done || completed == null) continue;
    final week = weekStartOf(completed.toLocal());
    if (done.containsKey(week)) done[week] = done[week]! + 1;
  }

  final load = <String?, ({int open, int overdue})>{};
  for (final task in tasks) {
    if (task.status == TaskStatus.done) continue;
    final current = load[task.assigneeId] ?? (open: 0, overdue: 0);
    load[task.assigneeId] = (open: current.open + 1, overdue: current.overdue + (isOverdue(task) ? 1 : 0));
  }
  final people = [
    for (final MapEntry(key: id, value: counts) in load.entries)
      PersonLoad(
        personId: id,
        name: id == null ? 'Unassigned' : workspace.person(id)?.displayName ?? 'Former member',
        open: counts.open,
        overdue: counts.overdue,
      ),
  ]..sort((a, b) {
      final byOverdue = b.overdue.compareTo(a.overdue);
      if (byOverdue != 0) return byOverdue;
      final byOpen = b.open.compareTo(a.open);
      return byOpen != 0 ? byOpen : a.name.compareTo(b.name);
    });

  final progress = [
    for (final project in projects)
      ProjectProgress(
        project: project,
        done: tasks.where((task) => task.projectId == project.id && task.status == TaskStatus.done).length,
        total: tasks.where((task) => task.projectId == project.id).length,
      ),
  ]..sort((a, b) => a.project.name.toLowerCase().compareTo(b.project.name.toLowerCase()));

  return Insights(
    open: tasks.where((task) => task.status != TaskStatus.done).length,
    overdue: tasks.where(isOverdue).length,
    inReview: byStatus[TaskStatus.inReview]!,
    doneThisWeek: done[thisWeek] ?? 0,
    byStatus: byStatus,
    weeks: [for (final week in weeks) WeekCount(week, done[week]!)],
    people: people,
    projects: progress,
  );
}
