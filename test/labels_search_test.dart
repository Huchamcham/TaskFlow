import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/home/home_screen.dart';
import 'package:taskflow/features/tasks/task_filter.dart';

import 'support/memory_preferences.dart';

void main() {
  test('labels attach to tasks and are unique per project', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    final id = (await repo.mutate(Operation.addLabel, {'p_project_id': 'launch', 'p_name': 'Blocked', 'p_color': 'orange'}))!;
    await repo.mutate(Operation.setTaskLabels, {'p_task_id': 'schedule', 'p_label_ids': [id]});
    var workspace = await repo.fetch();
    expect(workspace.labelsOfTask('schedule').single.name, 'Blocked');
    expect(workspace.labelsOfTask('schedule').single.color, LabelColor.orange);
    await expectLater(
      repo.mutate(Operation.addLabel, {'p_project_id': 'launch', 'p_name': 'blocked', 'p_color': 'red'}),
      throwsA(isA<WorkspaceException>()),
    );
    await repo.mutate(Operation.deleteLabel, {'p_id': id});
    workspace = await repo.fetch();
    expect(workspace.labelsOfTask('schedule'), isEmpty);
  });

  test('filters combine search words, assignee, priority, label and due date', () async {
    final workspace = await DemoWorkspaceRepository(MemoryPreferences()).fetch();
    List<String> ids(TaskFilter filter) =>
        workspace.tasks.where((task) => filter.matches(task, workspace)).map((task) => task.id).toList()..sort();

    expect(ids(const TaskFilter(query: 'launch announcement')), ['announce']);
    expect(ids(const TaskFilter(query: 'copywriting')), ['announce'], reason: 'search includes label names');
    expect(ids(const TaskFilter(priorities: {Priority.high})), ['access', 'announce']);
    expect(ids(const TaskFilter(labelNames: {'design'})), ['visuals']);
    expect(ids(const TaskFilter(assignees: {'demo-sam'})), ['schedule']);
    expect(ids(const TaskFilter(due: DueFilter.overdue)), ['access']);
    expect(ids(const TaskFilter(due: DueFilter.today)), ['announce']);
    expect(ids(const TaskFilter(priorities: {Priority.high}, due: DueFilter.today)), ['announce']);
    expect(const TaskFilter(query: 'x', priorities: {Priority.low}, due: DueFilter.week).count, 2);
  });

  testWidgets('search finds tasks across projects and shows their labels', (tester) async {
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

    await tester.tap(find.byTooltip('Search tasks'));
    await tester.pumpAndSettle();
    expect(find.text('Find any task'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'accessibility');
    await tester.pumpAndSettle();
    expect(find.text('Check form accessibility'), findsOneWidget);
    expect(find.text('Accessibility'), findsOneWidget);
    expect(find.text('1 task'), findsOneWidget);
  });

  testWidgets('project search narrows the list to matching tasks', (tester) async {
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
    await tester.tap(find.widgetWithText(NavigationDestination, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    expect(find.text('Schedule the release posts'), findsOneWidget);

    await tester.tap(find.byTooltip('Search and filter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'visuals');
    await tester.pumpAndSettle();
    expect(find.text('Review the launch visuals'), findsOneWidget);
    expect(find.text('Schedule the release posts'), findsNothing);
    expect(demoUserId, isNotEmpty);
  });
}
