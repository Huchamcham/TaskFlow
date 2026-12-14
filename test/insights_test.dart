import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/insights/insights.dart';
import 'package:taskflow/features/insights/insights_screen.dart';

import 'support/memory_preferences.dart';

void main() {
  late Workspace workspace;
  final now = DateTime.now();

  setUp(() async {
    workspace = await DemoWorkspaceRepository(MemoryPreferences()).fetch();
  });

  test('counts add up across statuses, open work, and people', () {
    final insights = computeInsights(workspace, now: now);
    final active = {for (final project in workspace.projects) if (!project.archived) project.id};
    final topLevel = workspace.tasks.where((task) => task.parentId == null && active.contains(task.projectId));
    expect(insights.total, topLevel.length);
    expect(insights.open + insights.byStatus[TaskStatus.done]!, insights.total);
    expect(insights.people.fold(0, (sum, person) => sum + person.open), insights.open);
    expect(insights.overdue, greaterThan(0), reason: 'The demo has an overdue task');
    expect(insights.people.first.overdue, greaterThan(0), reason: 'Most overdue comes first');
    expect(insights.people.first.name, 'Alex Rivera');
  });

  test('weeks run Monday to Sunday and end with this week', () {
    final insights = computeInsights(workspace, now: now);
    expect(insights.weeks, hasLength(8));
    expect(insights.weeks.last.start, weekStartOf(now));
    expect(insights.weeks.last.start.weekday, DateTime.monday);
    expect(insights.weeks.last.done, insights.doneThisWeek);
    expect(weekStartOf(DateTime(2026, 12, 13)), DateTime(2026, 12, 7));
    expect(weekStartOf(DateTime(2026, 12, 14)), DateTime(2026, 12, 14));
  });

  test('one project can be shown on its own', () {
    final insights = computeInsights(workspace, projectId: 'launch', now: now);
    final launch = workspace.tasks.where((task) => task.projectId == 'launch' && task.parentId == null);
    expect(insights.total, launch.length);
    expect(insights.projects.single.project.id, 'launch');
  });

  test('unassigned work is listed as Unassigned', () {
    final insights = computeInsights(workspace, now: now);
    final unassigned = workspace.tasks.where((task) =>
        task.parentId == null && task.assigneeId == null && task.status != TaskStatus.done &&
        !workspace.project(task.projectId)!.archived);
    if (unassigned.isNotEmpty) {
      expect(insights.people.map((person) => person.name), contains('Unassigned'));
    }
    expect(workspace.person(demoUserId), isNotNull);
  });

  testWidgets('Insights opens from a project and shows its charts', (tester) async {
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
    await tester.tap(find.byTooltip('Project options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();

    expect(find.byType(InsightsScreen), findsOneWidget);
    expect(find.text('Completed per week'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Open tasks by person'), 200);
    expect(find.text('Tasks by status'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
