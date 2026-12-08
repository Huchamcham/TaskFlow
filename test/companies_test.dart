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

import 'support/memory_preferences.dart';

void main() {
  test('the demo company has branches, departments, and placed people', () async {
    final workspace = await DemoWorkspaceRepository(MemoryPreferences()).fetch();
    expect(workspace.company('northwind')?.name, 'Northwind Trading');
    expect(workspace.companyBranches('northwind').map((branch) => branch.name), ['Kuala Lumpur', 'Riyadh']);
    expect(workspace.companyRole('northwind', demoUserId), CompanyRole.owner);
    expect(workspace.companyMember('northwind', 'demo-sam')?.branchId, 'kl');
    expect(workspace.projectPlacement(workspace.project('launch')!), 'Northwind Trading · Riyadh · Marketing');
  });

  test('creating a company makes you its owner and adds people by email', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    final id = (await repo.mutate(Operation.createCompany, {'p_name': 'Atlas'}))!;
    final added = await repo.mutate(Operation.companyInvite, {
      'p_company_id': id, 'p_email': 'jules@taskflow.example', 'p_role': 'member',
    });
    final pending = await repo.mutate(Operation.companyInvite, {
      'p_company_id': id, 'p_email': 'new@taskflow.example', 'p_role': 'admin',
    });
    final workspace = await repo.fetch();
    expect(workspace.companyRole(id, demoUserId), CompanyRole.owner);
    expect(added, 'added');
    expect(pending, 'pending');
    expect(workspace.companyInvites.single.role, CompanyRole.admin);
  });

  test('removing a branch keeps its people in the company', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.deleteBranch, {'p_id': 'kl'});
    final workspace = await repo.fetch();
    final sam = workspace.companyMember('northwind', 'demo-sam');
    expect(sam, isNotNull);
    expect(sam!.branchId, isNull);
  });

  test('the owner cannot be removed and leaving removes company project access', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await expectLater(
      repo.mutate(Operation.removeCompanyMember, {'p_company_id': 'northwind', 'p_user_id': demoUserId}),
      throwsA(isA<WorkspaceException>()),
    );
    await repo.mutate(Operation.removeCompanyMember, {'p_company_id': 'northwind', 'p_user_id': 'demo-sam'});
    final workspace = await repo.fetch();
    expect(workspace.companyMember('northwind', 'demo-sam'), isNull);
    expect(workspace.projectMembers('launch').any((member) => member.userId == 'demo-sam'), isFalse);
  });

  test('a project can move into a company branch and back to personal', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    await repo.mutate(Operation.setProjectCompany, {
      'p_project_id': 'site', 'p_company_id': 'northwind', 'p_branch_id': 'kl', 'p_department_id': 'design',
    });
    var workspace = await repo.fetch();
    expect(workspace.projectPlacement(workspace.project('site')!), 'Northwind Trading · Kuala Lumpur · Design');
    await repo.mutate(Operation.setProjectCompany, {
      'p_project_id': 'site', 'p_company_id': null, 'p_branch_id': null, 'p_department_id': null,
    });
    workspace = await repo.fetch();
    expect(workspace.project('site')!.companyId, isNull);
  });

  test('invite codes join a company once and unknown codes fail', () async {
    final repo = DemoWorkspaceRepository(MemoryPreferences());
    expect(await repo.mutate(Operation.joinCompany, {'p_code': 'NWT-WELCOME'}), 'northwind');
    await expectLater(
      repo.mutate(Operation.joinCompany, {'p_code': 'NOPE'}),
      throwsA(isA<WorkspaceException>()),
    );
  });

  testWidgets('companies open from Profile and show people by branch', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final preferences = MemoryPreferences();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        initialThemeProvider.overrideWithValue(ThemeMode.light),
      ],
      child: const TaskFlowApp(),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Companies'));
    await tester.pumpAndSettle();
    expect(find.text('Northwind Trading'), findsOneWidget);

    await tester.tap(find.text('Northwind Trading'));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsOneWidget);
    expect(find.text('Add people'), findsOneWidget);

    final riyadh = find.widgetWithText(ChoiceChip, 'Riyadh');
    await tester.ensureVisible(riyadh);
    await tester.pumpAndSettle();
    await tester.tap(riyadh);
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsNothing);

    await tester.tap(find.widgetWithText(Tab, 'Branches'));
    await tester.pumpAndSettle();
    expect(find.text('Malaysia · 1 person'), findsOneWidget);
  });
}
