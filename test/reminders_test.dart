import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/reminders/reminders.dart';

import 'support/memory_preferences.dart';

void main() {
  late Workspace workspace;
  final now = DateTime.now();

  setUp(() async {
    workspace = await DemoWorkspaceRepository(MemoryPreferences()).fetch();
  });

  Task taskOf(PlannedReminder reminder) => workspace.tasks.firstWhere((task) => task.id == reminder.taskId);

  test('reminders cover only my unfinished tasks with upcoming due dates', () {
    final planned = planReminders(workspace, demoUserId, ReminderTiming.both, DateTime(2000));
    expect(planned, isNotEmpty);
    for (final reminder in planned) {
      final task = taskOf(reminder);
      expect(task.assigneeId, demoUserId);
      expect(task.dueDate, isNotNull);
      expect(task.status, isNot(anyOf(TaskStatus.done, TaskStatus.inReview)));
      expect(reminder.when.hour, reminderHour);
    }
    final upcoming = planReminders(workspace, demoUserId, ReminderTiming.both, now);
    expect(upcoming.every((reminder) => reminder.when.isAfter(now)), isTrue);
    expect(planReminders(workspace, demoUserId, ReminderTiming.off, DateTime(2000)), isEmpty);
    expect(planReminders(workspace, 'someone-else', ReminderTiming.both, DateTime(2000)), isEmpty);
  });

  test('the day-before reminder comes a day earlier than the due-day one', () {
    final before = planReminders(workspace, demoUserId, ReminderTiming.dayBefore, DateTime(2000));
    final dueDay = planReminders(workspace, demoUserId, ReminderTiming.dueDay, DateTime(2000));
    expect(before.first.title, startsWith('Due tomorrow: '));
    expect(dueDay.first.title, startsWith('Due today: '));
    final due = taskOf(dueDay.first).dueDate!;
    expect(dueDay.first.when, DateTime(due.year, due.month, due.day, reminderHour));
    final matching = before.firstWhere((reminder) => reminder.taskId == dueDay.first.taskId);
    expect(matching.when, DateTime(due.year, due.month, due.day - 1, reminderHour));
    expect(matching.id, isNot(dueDay.first.id));
    expect(reminderId('task-1', 0), reminderId('task-1', 0));
    expect(reminderId('task-1', 0), lessThan(0x80000000));
  });

  test('syncing schedules, reschedules changes, and cancels what is no longer needed', () async {
    final platform = _FakeReminders();
    final sync = ReminderSync(platform);
    PlannedReminder reminder(String id, String title) => PlannedReminder(
      id: reminderId(id, 1), when: DateTime(2099, 1, 2, reminderHour), title: title, body: 'Launch',
      projectId: 'p', taskId: id,
    );

    await sync.apply([reminder('a', 'Due today: A'), reminder('b', 'Due today: B')]);
    expect(platform.scheduled.length, 2);
    expect(platform.permissionRequests, 1);

    await sync.apply([reminder('a', 'Due today: A renamed')]);
    expect(platform.scheduled.length, 1);
    expect(platform.scheduled.values.single, contains('A renamed'));

    final calls = platform.scheduleCalls;
    await sync.apply([reminder('a', 'Due today: A renamed')]);
    expect(platform.scheduleCalls, calls, reason: 'Unchanged reminders are left alone');

    await sync.apply(const []);
    expect(platform.scheduled, isEmpty);
    expect(platform.permissionRequests, 1);
  });

  test('tapping a reminder opens its task', () {
    final payload = PlannedReminder(
      id: 1, when: DateTime(2099), title: 't', body: 'b', projectId: 'launch', taskId: 'announce',
    ).payload;
    expect(reminderLocation(payload), '/projects/launch/tasks/announce');
    expect(reminderLocation('not json'), isNull);
  });
}

class _FakeReminders implements ReminderPlatform {
  final scheduled = <int, String>{};
  var permissionRequests = 0;
  var scheduleCalls = 0;

  @override
  Future<void> prepare() async {}
  @override
  Future<void> requestPermission() async => permissionRequests++;
  @override
  Future<Map<int, String?>> pending() async => Map.of(scheduled);
  @override
  Future<void> schedule(PlannedReminder reminder) async {
    scheduleCalls++;
    scheduled[reminder.id] = reminder.payload;
  }
  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
  @override
  Stream<String> get taps => const Stream.empty();
  @override
  Future<String?> launchPayload() async => null;
}
