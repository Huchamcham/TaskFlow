import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_provider.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/home/home_screen.dart';

import 'support/memory_preferences.dart';

void main() {
  test('company colleagues can be assigned and join the project, viewers cannot', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.setProjectCompany, {
      'p_project_id': 'site', 'p_company_id': 'northwind', 'p_branch_id': null, 'p_department_id': null,
    });
    var workspace = await repo.fetch();
    expect(workspace.projectRole('site', 'demo-sam'), ProjectRole.member, reason: 'company access');
    expect(workspace.assignablePeople('site').map((person) => person.id), contains('demo-sam'));

    await repo.mutate(Operation.updateTask, {'p_id': 'assets', 'p_patch': {'assignee_id': 'demo-sam'}});
    workspace = await repo.fetch();
    expect(workspace.projectMembers('site').any((member) => member.userId == 'demo-sam'), isTrue);
    expect(workspace.task('assets')!.assignedBy, demoUserId);

    expect(workspace.projectRole('launch', 'demo-rania'), ProjectRole.viewer);
    expect(workspace.assignablePeople('launch').map((person) => person.id), isNot(contains('demo-rania')));
    await expectLater(
      repo.mutate(Operation.updateTask, {'p_id': 'schedule', 'p_patch': {'assignee_id': 'demo-rania'}}),
      throwsA(isA<WorkspaceException>()),
    );
  });

  test('a required file must be uploaded before submitting, then approval completes it', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    expect((await repo.fetch()).task('announce')!.needsReview, isTrue);
    await expectLater(
      repo.mutate(Operation.submitTask, {'p_id': 'announce', 'p_note': ''}),
      throwsA(isA<WorkspaceException>()),
    );
    await repo.mutate(Operation.addFile, {
      'p_task_id': 'announce', 'p_kind': 'submission', 'p_name': 'announcement.docx',
      'p_path': 'launch/announce/1-announcement.docx', 'p_size': 2048, 'p_mime': 'application/msword',
    });
    await repo.mutate(Operation.submitTask, {'p_id': 'announce', 'p_note': 'Draft attached'});
    var workspace = await repo.fetch();
    expect(workspace.task('announce')!.status, TaskStatus.inReview);
    expect(workspace.taskFiles('announce', FileKind.submission).single.name, 'announcement.docx');
    expect(workspace.taskComments('announce').last.body, 'Draft attached');

    await expectLater(
      repo.mutate(Operation.reviewTask, {'p_id': 'announce', 'p_approve': false, 'p_note': ''}),
      throwsA(isA<WorkspaceException>()),
      reason: 'sending back needs a note',
    );
    await repo.mutate(Operation.reviewTask, {'p_id': 'announce', 'p_approve': true, 'p_note': ''});
    workspace = await repo.fetch();
    expect(workspace.task('announce')!.isDone, isTrue);
    final history = await repo.activity('announce');
    expect(history.map((entry) => entry.kind), containsAll(['file_added', 'submitted', 'approved']));
  });

  test('attaching a file stores it and records it on the task', () async {
    final container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(MemoryPreferences()),
    ]);
    addTearDown(container.dispose);
    container.listen(workspaceProvider, (_, _) {});
    await container.read(sessionProvider.future);
    final workspace = await container.read(workspaceProvider.future);
    await container.read(workspaceProvider.notifier).attachFile(
      workspace.task('schedule')!, FileKind.brief, 'posting plan.csv', Uint8List.fromList('day,post\n'.codeUnits),
    );
    final updated = container.read(workspaceProvider).value!;
    final file = updated.taskFiles('schedule', FileKind.brief).single;
    expect(file.name, 'posting plan.csv');
    expect(file.mimeType, 'text/csv');
    expect(file.path, startsWith('launch/schedule/'));
  });

  testWidgets('the assigner approves work submitted for review', (tester) async {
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
    await tester.tap(find.widgetWithText(NavigationDestination, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    expect(find.text('In review'), findsOneWidget);

    await tester.tap(find.text('Review the launch visuals'));
    await tester.pumpAndSettle();
    final approve = find.widgetWithText(FilledButton, 'Approve');
    await tester.scrollUntilVisible(approve, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('launch-visuals.zip'), findsOneWidget);
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(find.text('Approved and complete.'), findsOneWidget);
  });
}
