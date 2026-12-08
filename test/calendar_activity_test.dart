import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/home/home_screen.dart';

import 'support/memory_preferences.dart';

void main() {
  test('recurrence rules find the next due date', () {
    expect(Recurrence.daily.next(DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
    expect(Recurrence.weekdays.next(DateTime(2026, 12, 11)), DateTime(2026, 12, 14));
    expect(Recurrence.weekly.next(DateTime(2026, 12, 8)), DateTime(2026, 12, 15));
    expect(Recurrence.monthly.next(DateTime(2026, 1, 31)), DateTime(2026, 2, 28));
    expect(Recurrence.yearly.next(DateTime(2028, 2, 29)), DateTime(2029, 2, 28));
  });

  test('completing a recurring task creates the next one and records history', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.setTaskLabels, {'p_task_id': 'schedule', 'p_label_ids': ['label-copy']});
    await repo.mutate(Operation.updateTask, {'p_id': 'schedule', 'p_patch': {'recurrence': 'weekly'}});
    final before = (await repo.fetch()).task('schedule')!;
    await repo.mutate(Operation.updateTask, {'p_id': 'schedule', 'p_patch': {'status': 'done'}});

    final workspace = await repo.fetch();
    final copies = workspace.tasks.where((task) => task.title == 'Schedule the release posts').toList();
    expect(copies, hasLength(2));
    final next = copies.firstWhere((task) => task.id != 'schedule');
    expect(next.status, TaskStatus.todo);
    expect(next.recurrence, Recurrence.weekly);
    expect(next.dueDate, Recurrence.weekly.next(before.dueDate!));
    expect(workspace.labelsOfTask(next.id).map((label) => label.name), ['Copywriting']);
    expect(workspace.task('schedule')!.recurrence, isNull);

    final history = await repo.activity('schedule');
    expect(history.map((entry) => entry.kind), containsAll(['labeled', 'recurrence', 'status', 'repeated']));
    expect(history.first.kind, 'repeated', reason: 'newest first');
  });

  testWidgets('My Tasks opens a calendar of tasks due each day', (tester) async {
    await _openDemo(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'My Tasks'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Draft launch announcement'), findsOneWidget, reason: 'due today and assigned to me');
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Draft launch announcement'), findsNothing);
  });

  testWidgets('task details show repeat options and history', (tester) async {
    await _openDemo(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Projects'));
    await tester.pumpAndSettle();
    final project = find.text('Client onboarding');
    await tester.scrollUntilVisible(project, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(project);
    await tester.pumpAndSettle();
    expect(find.text('Every week'), findsOneWidget, reason: 'the repeating task shows its rule');
    await tester.tap(find.text('Send the weekly client update'));
    await tester.pumpAndSettle();
    final activity = find.text('Activity');
    await tester.scrollUntilVisible(activity, 200, scrollable: find.byType(Scrollable).first);
    expect(activity, findsOneWidget);
    expect(find.text('Completing this task creates the next one.'), findsOneWidget);
  });
}

Future<void> _openDemo(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      preferencesProvider.overrideWithValue(MemoryPreferences()),
      initialThemeProvider.overrideWithValue(ThemeMode.light),
    ],
    child: const TaskFlowApp(),
  ));
  await tester.pumpAndSettle();
  expect(find.byType(HomeScreen), findsOneWidget);
}
