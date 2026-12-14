import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device_preferences.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

const reminderPreferenceKey = 'taskflow.reminders.v1';

/// Which days due-date reminders arrive. They arrive at the time the person chose.
enum ReminderTiming {
  both('Day before and on the day', 'both'),
  dayBefore('Day before', 'day_before'),
  dueDay('On the day', 'due_day'),
  off('Off', 'off');

  const ReminderTiming(this.label, this.key);

  final String label;
  final String key;

  static ReminderTiming fromKey(String? key) =>
      values.where((timing) => timing.key == key).firstOrNull ?? both;

  bool get remindsDayBefore => this == both || this == dayBefore;
  bool get remindsOnDay => this == both || this == dueDay;
}

/// The default time reminders arrive, until the person picks another.
const reminderHour = 9;

/// A time of day for reminders, in the phone's local time.
typedef ReminderTime = ({int hour, int minute});

const defaultReminderTime = (hour: reminderHour, minute: 0);

const reminderTimePreferenceKey = 'taskflow.reminders.time.v1';

/// When reminders arrive each day. Stored on the phone as "HH:MM".
final reminderTimeProvider = AsyncNotifierProvider<ReminderTimeController, ReminderTime>(ReminderTimeController.new);

class ReminderTimeController extends AsyncNotifier<ReminderTime> {
  @override
  Future<ReminderTime> build() async {
    try {
      return parseReminderTime(await ref.watch(preferencesProvider).read(reminderTimePreferenceKey));
    } catch (_) {
      return defaultReminderTime;
    }
  }

  Future<void> select(ReminderTime time) async {
    state = AsyncData(time);
    await ref.read(preferencesProvider).write(reminderTimePreferenceKey,
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}');
  }
}

ReminderTime parseReminderTime(String? saved) {
  final parts = saved?.split(':');
  final hour = int.tryParse(parts?.first ?? ''), minute = int.tryParse(parts?.elementAtOrNull(1) ?? '');
  if (hour == null || minute == null || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return defaultReminderTime;
  }
  return (hour: hour, minute: minute);
}

/// The most reminders kept scheduled at once. Android allows a few hundred per app.
const maxReminders = 60;

class PlannedReminder {
  const PlannedReminder({
    required this.id, required this.when, required this.title, required this.body,
    this.projectId, this.taskId,
  });

  final int id;
  final DateTime when;
  final String title;
  final String body;
  final String? projectId;
  final String? taskId;

  /// The screen a tap opens: the task, the project, or Insights for a summary.
  String get route => switch ((projectId, taskId)) {
    (final project?, final task?) => '/projects/${Uri.encodeComponent(project)}/tasks/${Uri.encodeComponent(task)}',
    (final project?, null) => '/projects/${Uri.encodeComponent(project)}',
    _ => '/insights',
  };

  /// Also records what was scheduled, so a changed reminder is rescheduled.
  String get payload => jsonEncode({
    'route': route, 'project': projectId, 'task': taskId,
    'at': when.toIso8601String(), 'title': title, 'body': body,
  });
}

/// Reminders for the person's tasks and projects:
/// - unfinished tasks assigned to them, before and on the due date;
/// - projects they can edit, before and on the due date, and the day after if tasks
///   are still open;
/// - with [overdueSummary], a morning summary of their projects with overdue tasks or
///   past their due date.
List<PlannedReminder> planReminders(
  Workspace workspace, String userId, ReminderTiming timing, DateTime now,
  {bool overdueSummary = false, ReminderTime time = defaultReminderTime}
) {
  final planned = <PlannedReminder>[];
  void add(PlannedReminder reminder) {
    if (reminder.when.isAfter(now)) planned.add(reminder);
  }
  DateTime at(DateTime day, [int offset = 0]) =>
      DateTime(day.year, day.month, day.day + offset, time.hour, time.minute);
  bool open(Task task) => task.status != TaskStatus.done;

  if (timing != ReminderTiming.off) {
    for (final task in workspace.tasks) {
      final due = task.dueDate;
      if (due == null || task.assigneeId != userId) continue;
      if (task.status == TaskStatus.done || task.status == TaskStatus.inReview) continue;
      final project = workspace.project(task.projectId)?.name ?? 'TaskFlow';
      if (timing.remindsDayBefore) {
        add(PlannedReminder(id: reminderId(task.id, 0), when: at(due, -1), title: 'Due tomorrow: ${task.title}',
          body: project, projectId: task.projectId, taskId: task.id));
      }
      if (timing.remindsOnDay) {
        add(PlannedReminder(id: reminderId(task.id, 1), when: at(due), title: 'Due today: ${task.title}',
          body: project, projectId: task.projectId, taskId: task.id));
      }
    }
  }

  final editable = [
    for (final project in workspace.projects)
      if (!project.archived && workspace.canEdit(project.id, userId)) project,
  ];
  final mainTasks = [for (final task in workspace.tasks) if (task.parentId == null) task];

  if (timing != ReminderTiming.off) {
    for (final project in editable) {
      final due = project.dueDate;
      if (due == null) continue;
      final remaining = mainTasks.where((task) => task.projectId == project.id && open(task)).length;
      if (remaining == 0) continue;
      final left = '$remaining ${remaining == 1 ? 'task' : 'tasks'} still open';
      if (timing.remindsDayBefore) {
        add(PlannedReminder(id: reminderId('project:${project.id}', 0), when: at(due, -1),
          title: 'Project due tomorrow: ${project.name}', body: left, projectId: project.id));
      }
      if (timing.remindsOnDay) {
        add(PlannedReminder(id: reminderId('project:${project.id}', 1), when: at(due),
          title: 'Project due today: ${project.name}', body: left, projectId: project.id));
      }
      add(PlannedReminder(id: reminderId('project-overdue:${project.id}', 0), when: at(due, 1),
        title: 'Project overdue: ${project.name}', body: '$left after the due date', projectId: project.id));
    }
  }

  if (overdueSummary) {
    // One summary each morning for the next week, from what is known now. It is
    // recalculated whenever the workspace changes.
    final today = DateTime(now.year, now.month, now.day);
    for (var offset = 0; offset < summaryDays; offset++) {
      final day = DateTime(today.year, today.month, today.day + offset);
      // Each project with overdue tasks, or past its own due date with tasks still open.
      final notes = <(Project, int, String)>[];
      for (final project in editable) {
        final tasks = [for (final task in mainTasks) if (task.projectId == project.id && open(task)) task];
        final late = tasks.where((task) => task.dueDate != null && task.dueDate!.isBefore(day)).length;
        final projectLate = project.dueDate != null && project.dueDate!.isBefore(day) && tasks.isNotEmpty;
        if (late > 0) {
          notes.add((project, late, '${project.name}: $late overdue'));
        } else if (projectLate) {
          notes.add((project, 0, '${project.name}: past its due date'));
        }
      }
      if (notes.isEmpty) continue;
      notes.sort((a, b) => b.$2.compareTo(a.$2));
      final title = notes.length == 1
          ? 'Overdue work in ${notes.single.$1.name}'
          : 'Overdue work in ${notes.length} projects';
      final body = notes.take(4).map((note) => note.$3).join(' · ');
      add(PlannedReminder(
        id: reminderId('summary:${dateKey(day)}', 0), when: at(day), title: title,
        body: notes.length > 4 ? '$body · and more' : body,
        projectId: notes.length == 1 ? notes.single.$1.id : null,
      ));
    }
  }

  planned.sort((a, b) => a.when.compareTo(b.when));
  return planned.take(maxReminders).toList();
}

/// How many mornings ahead the overdue summary is scheduled.
const summaryDays = 7;

/// A stable notification id for a task's reminder, within Android's 32-bit range.
int reminderId(String taskId, int kind) {
  var hash = 0x811c9dc5;
  for (final unit in taskId.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return (hash & 0x3fffffff) * 2 + kind;
}

/// The phone's notification system. Tests and demo builds use [NoReminders].
abstract interface class ReminderPlatform {
  Future<void> prepare();
  Future<void> requestPermission();
  Future<Map<int, String?>> pending();
  Future<void> schedule(PlannedReminder reminder);
  Future<void> cancel(int id);

  /// Payloads of reminders the person tapped while the app was open.
  Stream<String> get taps;

  /// The payload of the reminder that opened the app, if any.
  Future<String?> launchPayload();
}

class NoReminders implements ReminderPlatform {
  const NoReminders();

  @override
  Future<void> prepare() async {}
  @override
  Future<void> requestPermission() async {}
  @override
  Future<Map<int, String?>> pending() async => const {};
  @override
  Future<void> schedule(PlannedReminder reminder) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Stream<String> get taps => const Stream.empty();
  @override
  Future<String?> launchPayload() async => null;
}

final reminderPlatformProvider = Provider<ReminderPlatform>((ref) => const NoReminders());

const overdueSummaryPreferenceKey = 'taskflow.reminders.overdue.v1';

/// Whether the morning summary of projects with overdue tasks is on (it is by default).
final overdueSummaryProvider = AsyncNotifierProvider<OverdueSummaryController, bool>(OverdueSummaryController.new);

class OverdueSummaryController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      return await ref.watch(preferencesProvider).read(overdueSummaryPreferenceKey) != 'off';
    } catch (_) {
      return true;
    }
  }

  Future<void> select(bool on) async {
    state = AsyncData(on);
    await ref.read(preferencesProvider).write(overdueSummaryPreferenceKey, on ? 'on' : 'off');
  }
}

final reminderTimingProvider = AsyncNotifierProvider<ReminderTimingController, ReminderTiming>(
  ReminderTimingController.new,
);

class ReminderTimingController extends AsyncNotifier<ReminderTiming> {
  @override
  Future<ReminderTiming> build() async {
    try {
      return ReminderTiming.fromKey(await ref.watch(preferencesProvider).read(reminderPreferenceKey));
    } catch (_) {
      return ReminderTiming.both;
    }
  }

  Future<void> select(ReminderTiming timing) async {
    state = AsyncData(timing);
    await ref.read(preferencesProvider).write(reminderPreferenceKey, timing.key);
  }
}

/// Keeps the phone's scheduled reminders in step with the active account's tasks.
final reminderSyncProvider = Provider<ReminderSync>((ref) {
  final sync = ReminderSync(ref.watch(reminderPlatformProvider));
  void update() {
    final timing = ref.read(reminderTimingProvider).value;
    final summary = ref.read(overdueSummaryProvider).value;
    final time = ref.read(reminderTimeProvider).value;
    if (timing == null || summary == null || time == null) return;
    final userId = ref.read(sessionProvider).value?.id;
    if (userId == null) {
      unawaited(sync.apply(const []));
      return;
    }
    final workspace = ref.read(workspaceProvider).value;
    if (workspace == null) return;
    unawaited(sync.apply(planReminders(workspace, userId, timing, DateTime.now(), overdueSummary: summary, time: time)));
  }
  ref.listen(sessionProvider, (_, _) => update());
  ref.listen(workspaceProvider, (_, _) => update());
  ref.listen(reminderTimingProvider, (_, _) => update());
  ref.listen(overdueSummaryProvider, (_, _) => update());
  ref.listen(reminderTimeProvider, (_, _) => update());
  update();
  return sync;
});

class ReminderSync {
  ReminderSync(this._platform);

  final ReminderPlatform _platform;
  List<PlannedReminder>? _next;
  Future<void>? _running;
  var _askedPermission = false;

  /// Applies the newest plan. Plans that arrive while one is applying are merged.
  Future<void> apply(List<PlannedReminder> plan) {
    _next = plan;
    return _running ??= _drain().whenComplete(() => _running = null);
  }

  Future<void> _drain() async {
    while (_next != null) {
      final plan = _next!;
      _next = null;
      try {
        await _apply(plan);
      } catch (_) {
        // Reminders are best-effort; the next workspace change tries again.
      }
    }
  }

  Future<void> _apply(List<PlannedReminder> plan) async {
    await _platform.prepare();
    if (plan.isNotEmpty && !_askedPermission) {
      _askedPermission = true;
      await _platform.requestPermission();
    }
    final pending = await _platform.pending();
    final wanted = {for (final reminder in plan) reminder.id: reminder};
    for (final MapEntry(key: id, value: payload) in pending.entries) {
      if (wanted[id]?.payload != payload) await _platform.cancel(id);
    }
    for (final reminder in plan) {
      if (pending[reminder.id] != reminder.payload) await _platform.schedule(reminder);
    }
  }
}

/// The screen a reminder opens, or null for an unknown payload.
String? reminderLocation(String payload) {
  try {
    final data = jsonDecode(payload);
    if (data is! Map) return null;
    final route = data['route'];
    if (route is String && route.startsWith('/')) return route;
    final project = data['project'], task = data['task'];
    if (project is! String || task is! String) return null;
    return '/projects/${Uri.encodeComponent(project)}/tasks/${Uri.encodeComponent(task)}';
  } catch (_) {
    return null;
  }
}
