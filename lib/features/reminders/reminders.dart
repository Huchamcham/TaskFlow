import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device_preferences.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

const reminderPreferenceKey = 'taskflow.reminders.v1';

/// When due-date reminders arrive. Reminders go out at 9 AM local time.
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

const reminderHour = 9;

/// The most reminders kept scheduled at once. Android allows a few hundred per app.
const maxReminders = 60;

class PlannedReminder {
  const PlannedReminder({
    required this.id, required this.when, required this.title, required this.body,
    required this.projectId, required this.taskId,
  });

  final int id;
  final DateTime when;
  final String title;
  final String body;
  final String projectId;
  final String taskId;

  /// Also records what was scheduled, so a changed task is rescheduled.
  String get payload => jsonEncode({
    'project': projectId, 'task': taskId, 'at': when.toIso8601String(), 'title': title, 'body': body,
  });
}

/// Reminders for unfinished tasks assigned to [userId] that have a due date.
List<PlannedReminder> planReminders(
  Workspace workspace, String userId, ReminderTiming timing, DateTime now,
) {
  if (timing == ReminderTiming.off) return const [];
  final planned = <PlannedReminder>[];
  for (final task in workspace.tasks) {
    final due = task.dueDate;
    if (due == null || task.assigneeId != userId) continue;
    if (task.status == TaskStatus.done || task.status == TaskStatus.inReview) continue;
    final project = workspace.project(task.projectId)?.name ?? 'TaskFlow';
    final day = DateTime(due.year, due.month, due.day, reminderHour);
    void add(int kind, DateTime when, String title) {
      if (!when.isAfter(now)) return;
      planned.add(PlannedReminder(
        id: reminderId(task.id, kind), when: when, title: title, body: project,
        projectId: task.projectId, taskId: task.id,
      ));
    }
    if (timing.remindsDayBefore) {
      add(0, DateTime(due.year, due.month, due.day - 1, reminderHour), 'Due tomorrow: ${task.title}');
    }
    if (timing.remindsOnDay) add(1, day, 'Due today: ${task.title}');
  }
  planned.sort((a, b) => a.when.compareTo(b.when));
  return planned.take(maxReminders).toList();
}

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
    if (timing == null) return;
    final userId = ref.read(sessionProvider).value?.id;
    if (userId == null) {
      unawaited(sync.apply(const []));
      return;
    }
    final workspace = ref.read(workspaceProvider).value;
    if (workspace == null) return;
    unawaited(sync.apply(planReminders(workspace, userId, timing, DateTime.now())));
  }
  ref.listen(sessionProvider, (_, _) => update());
  ref.listen(workspaceProvider, (_, _) => update());
  ref.listen(reminderTimingProvider, (_, _) => update());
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

/// The task screen a reminder opens, or null for an unknown payload.
String? reminderLocation(String payload) {
  try {
    final data = jsonDecode(payload);
    if (data is! Map) return null;
    final project = data['project'], task = data['task'];
    if (project is! String || task is! String) return null;
    return '/projects/${Uri.encodeComponent(project)}/tasks/${Uri.encodeComponent(task)}';
  } catch (_) {
    return null;
  }
}
