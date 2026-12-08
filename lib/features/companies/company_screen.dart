import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class CompanyScreen extends ConsumerWidget {
  const CompanyScreen({super.key, required this.companyId});

  final String companyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(sessionProvider).value?.id;
    final workspace = ref.watch(workspaceProvider).asData?.value;
    final company = workspace?.company(companyId);
    final role = workspace?.companyRole(companyId, userId);
    final admin = role?.canManage == true;
    final tabs = [
      const Tab(text: 'People'),
      const Tab(text: 'Branches'),
      const Tab(text: 'Departments'),
      const Tab(text: 'Projects'),
      if (admin) const Tab(text: 'Invites'),
    ];
    return DefaultTabController(
      key: ValueKey('company-tabs-$admin'),
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(company?.name ?? 'Company'),
          actions: [
            if (company != null && role != null) _CompanyMenu(company: company, role: role, userId: userId!),
          ],
          bottom: company == null || role == null
              ? null
              : TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: tabs),
        ),
        body: WorkspaceGate(builder: (workspace) {
          final company = workspace.company(companyId);
          final role = workspace.companyRole(companyId, userId);
          if (company == null || role == null || userId == null) {
            return Center(child: EmptyPanel(
              icon: Icons.domain_disabled_outlined,
              title: 'Company unavailable',
              message: 'It may have been deleted or you are no longer a member.',
              action: FilledButton.tonal(onPressed: () => context.go('/companies'), child: const Text('Go to companies')),
            ));
          }
          final view = _CompanyView(company: company, workspace: workspace, userId: userId, role: role);
          return TabBarView(children: [
            _PeopleTab(view: view),
            _BranchesTab(view: view),
            _DepartmentsTab(view: view),
            _ProjectsTab(view: view),
            if (role.canManage) _InvitesTab(view: view),
          ]);
        }),
      ),
    );
  }
}

/// Everything a tab needs to render one company for the signed-in person.
class _CompanyView {
  const _CompanyView({required this.company, required this.workspace, required this.userId, required this.role});

  final Company company;
  final Workspace workspace;
  final String userId;
  final CompanyRole role;

  bool get admin => role.canManage;
  bool get owner => role == CompanyRole.owner;
}

WorkspaceController _actions(WidgetRef ref) => ref.read(workspaceProvider.notifier);

class _CompanyMenu extends ConsumerWidget {
  const _CompanyMenu({required this.company, required this.role, required this.userId});

  final Company company;
  final CompanyRole role;
  final String userId;

  Future<void> _select(BuildContext context, WidgetRef ref, String action) async {
    switch (action) {
      case 'rename':
        final name = await requestText(context, title: 'Rename company', label: 'Company name',
          submitLabel: 'Save', initial: company.name);
        if (name != null && context.mounted) {
          await tryAction(context, () => _actions(ref).renameCompany(company.id, name));
        }
      case 'leave':
        final confirmed = await confirmAction(context, title: 'Leave ${company.name}?',
          message: 'You will also lose access to its projects, except ones you own.', button: 'Leave company');
        if (!confirmed || !context.mounted) return;
        final router = GoRouter.of(context);
        if (await tryAction(context, () => _actions(ref).removeCompanyMember(company.id, userId))) {
          router.go('/companies');
        }
      case 'delete':
        final confirmed = await confirmAction(context, title: 'Delete ${company.name}?',
          message: 'Branches, departments, and invitations are deleted. Projects stay, as personal projects.',
          button: 'Delete company');
        if (!confirmed || !context.mounted) return;
        final router = GoRouter.of(context);
        if (await tryAction(context, () => _actions(ref).deleteCompany(company.id))) router.go('/companies');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopupMenuButton<String>(
    tooltip: 'Company options',
    onSelected: (action) => _select(context, ref, action),
    itemBuilder: (context) => [
      if (role.canManage) const PopupMenuItem(value: 'rename', child: Text('Rename company')),
      if (role != CompanyRole.owner) const PopupMenuItem(value: 'leave', child: Text('Leave company')),
      if (role == CompanyRole.owner) const PopupMenuItem(value: 'delete', child: Text('Delete company')),
    ],
  );
}

class _TabList extends ConsumerWidget {
  const _TabList({required this.children, this.header});

  final List<Widget> children;
  final Widget? header;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: ref.read(workspaceProvider.notifier).refresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        if (header != null) ...[header!, const SizedBox(height: 14)],
        ...children,
      ],
    ),
  );
}

// People ----------------------------------------------------------------------

class _PeopleTab extends ConsumerStatefulWidget {
  const _PeopleTab({required this.view});
  final _CompanyView view;

  @override
  ConsumerState<_PeopleTab> createState() => _PeopleTabState();
}

class _PeopleTabState extends ConsumerState<_PeopleTab> {
  /// null shows everyone; '' shows people without a branch.
  String? _branch;

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final workspace = view.workspace;
    final branches = workspace.companyBranches(view.company.id);
    final everyone = workspace.membersOfCompany(view.company.id);
    final shown = everyone.where((member) => switch (_branch) {
      null => true,
      '' => member.branchId == null,
      final id => member.branchId == id,
    }).toList();
    return _TabList(
      header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (view.admin) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () => showDialog<void>(context: context, builder: (_) => _AddPersonDialog(view: view)),
              icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Add people'),
            ),
            OutlinedButton.icon(
              onPressed: () => _shareNewCode(context, ref, view),
              icon: const Icon(Icons.vpn_key_outlined), label: const Text('Invite code'),
            ),
          ]),
          const SizedBox(height: 14),
        ],
        if (branches.isNotEmpty)
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (final (value, label) in [
              (null, 'Everyone'),
              for (final branch in branches) (branch.id, branch.name),
              ('', 'No branch'),
            ])
              Padding(padding: const EdgeInsets.only(right: 7), child: ChoiceChip(
                label: Text(label),
                selected: _branch == value,
                showCheckmark: false,
                onSelected: (_) => setState(() => _branch = value),
              )),
          ])),
      ]),
      children: [
        if (shown.isEmpty)
          const EmptyPanel(icon: Icons.groups_outlined, title: 'Nobody here yet'),
        for (final member in shown)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: _MemberCard(view: view, member: member)),
      ],
    );
  }
}

String _memberDetails(Workspace workspace, CompanyMember member) => [
  member.role.label,
  if (member.jobTitle.isNotEmpty) member.jobTitle,
  if (workspace.branch(member.branchId) case final branch?) branch.name,
  if (workspace.department(member.departmentId) case final department?) department.name,
].join(' · ');

class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.view, required this.member});

  final _CompanyView view;
  final CompanyMember member;

  bool get _editable =>
      member.userId == view.userId || view.owner || (view.admin && member.role == CompanyRole.member);

  @override
  Widget build(BuildContext context) {
    final person = view.workspace.person(member.userId);
    final self = member.userId == view.userId;
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
      onTap: _editable ? () => showModalBottomSheet<void>(
        context: context, isScrollControlled: true, useSafeArea: true,
        builder: (_) => _MemberSheet(view: view, member: member),
      ) : null,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: PersonAvatar(person, radius: 18),
        title: Text(self ? '${person?.displayName ?? 'You'} (you)' : person?.displayName ?? 'Teammate'),
        subtitle: Text(_memberDetails(view.workspace, member)),
        trailing: _editable ? const Icon(Icons.edit_outlined) : null,
      ),
    );
  }
}

class _MemberSheet extends ConsumerStatefulWidget {
  const _MemberSheet({required this.view, required this.member});

  final _CompanyView view;
  final CompanyMember member;

  @override
  ConsumerState<_MemberSheet> createState() => _MemberSheetState();
}

class _MemberSheetState extends ConsumerState<_MemberSheet> {
  late String _branch = widget.member.branchId ?? '';
  late String _department = widget.member.departmentId ?? '';
  late CompanyRole _role = widget.member.role;
  late final _title = TextEditingController(text: widget.member.jobTitle);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _self => widget.member.userId == widget.view.userId;
  bool get _canChangeRole => widget.view.owner && widget.member.role != CompanyRole.owner;
  bool get _canRemove => !_self && widget.member.role != CompanyRole.owner &&
      (widget.view.owner || (widget.view.admin && widget.member.role == CompanyRole.member));

  Future<void> _save() async {
    final member = widget.member;
    final patch = <String, dynamic>{
      if (_branch != (member.branchId ?? '')) 'branch_id': _branch.isEmpty ? null : _branch,
      if (_department != (member.departmentId ?? '')) 'department_id': _department.isEmpty ? null : _department,
      if (_title.text.trim() != member.jobTitle) 'job_title': _title.text.trim(),
      if (_canChangeRole && _role != member.role) 'role': _role.name,
    };
    if (patch.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await _actions(ref).updateCompanyMember(member.companyId, member.userId, patch);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() { _busy = false; _error = friendlyError(error); });
    }
  }

  Future<void> _remove() async {
    final name = widget.view.workspace.person(widget.member.userId)?.displayName ?? 'this person';
    final confirmed = await confirmAction(context, title: 'Remove $name?',
      message: 'They will lose access to the company and its projects, except ones they own.', button: 'Remove');
    if (!confirmed || !mounted) return;
    final navigator = Navigator.of(context);
    if (await tryAction(context, () => _actions(ref).removeCompanyMember(widget.member.companyId, widget.member.userId))) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.view.workspace;
    final companyId = widget.view.company.id;
    final person = workspace.person(widget.member.userId);
    final insets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + insets.bottom),
      child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            PersonAvatar(person, radius: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(person?.displayName ?? 'Teammate', style: Theme.of(context).textTheme.titleLarge)),
          ]),
          const SizedBox(height: 18),
          TextField(
            controller: _title, enabled: !_busy, maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Job title (optional)', counterText: ''),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _branch, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Branch'),
            items: [
              const DropdownMenuItem(value: '', child: Text('No branch')),
              for (final branch in workspace.companyBranches(companyId))
                DropdownMenuItem(value: branch.id, child: Text(
                  branch.location.isEmpty ? branch.name : '${branch.name} (${branch.location})',
                  overflow: TextOverflow.ellipsis,
                )),
            ],
            onChanged: _busy ? null : (value) => setState(() => _branch = value ?? ''),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _department, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Department'),
            items: [
              const DropdownMenuItem(value: '', child: Text('No department')),
              for (final department in workspace.companyDepartments(companyId))
                DropdownMenuItem(value: department.id, child: Text(department.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (value) => setState(() => _department = value ?? ''),
          ),
          if (_canChangeRole) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<CompanyRole>(
              initialValue: _role, isExpanded: true,
              decoration: const InputDecoration(labelText: 'Role'),
              items: [
                for (final role in [CompanyRole.admin, CompanyRole.member])
                  DropdownMenuItem(value: role, child: Text(role.label)),
              ],
              onChanged: _busy ? null : (value) => setState(() => _role = value ?? _role),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 18),
          FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
          if (_canRemove) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _busy ? null : _remove,
              icon: const Icon(Icons.person_remove_outlined),
              label: const Text('Remove from company'),
            ),
          ],
        ],
      )),
    );
  }
}

class _AddPersonDialog extends ConsumerStatefulWidget {
  const _AddPersonDialog({required this.view});
  final _CompanyView view;

  @override
  ConsumerState<_AddPersonDialog> createState() => _AddPersonDialogState();
}

class _AddPersonDialogState extends ConsumerState<_AddPersonDialog> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  CompanyRole _role = CompanyRole.member;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await _actions(ref).inviteToCompany(
        widget.view.company.id, _email.text.trim().toLowerCase(), _role,
      );
      if (!mounted) return;
      showNotice(context, switch (result) {
        'added' => 'Added to ${widget.view.company.name}.',
        'already_member' => 'This person is already in the company.',
        _ => 'Invitation saved. They join when they sign up and confirm this email.',
      });
      Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() { _busy = false; _error = friendlyError(error); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Add people'),
    content: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('People with a TaskFlow account are added right away. Anyone else joins when they sign up with this email.'),
      const SizedBox(height: 12),
      TextFormField(
        controller: _email, enabled: !_busy, autofocus: true, maxLength: 254,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: 'Email address', counterText: ''),
        validator: (value) => validEmail(value ?? '') ? null : 'Enter a valid email address.',
        onFieldSubmitted: (_) => _submit(),
      ),
      if (widget.view.owner) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<CompanyRole>(
          initialValue: _role, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Role'),
          items: [
            for (final role in [CompanyRole.member, CompanyRole.admin])
              DropdownMenuItem(value: role, child: Text(role.label)),
          ],
          onChanged: _busy ? null : (value) => setState(() => _role = value ?? _role),
        ),
      ],
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    ])),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Adding…' : 'Add')),
    ],
  );
}

String _inviteText(String company, String code) =>
    'Join $company on TaskFlow. Open TaskFlow, go to Profile, then Companies, '
    'tap "Join with a code", and enter: $code';

Future<void> _copyCode(BuildContext context, String company, String code) async {
  final copied = await tryAction(context, () => Clipboard.setData(ClipboardData(text: _inviteText(company, code))));
  if (copied && context.mounted) showNotice(context, 'Invitation copied. Paste it in a message to your teammate.');
}

Future<void> _shareNewCode(BuildContext context, WidgetRef ref, _CompanyView view) async {
  String? code;
  final created = await tryAction(context, () async {
    code = await _actions(ref).createCompanyLink(view.company.id, CompanyRole.member);
  });
  if (!created || code == null || !context.mounted) return;
  await showDialog<void>(context: context, builder: (context) => AlertDialog(
    title: const Text('Invite code'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Anyone with this code can join as a member for the next 7 days.'),
      const SizedBox(height: 14),
      SelectableText(code!, style: Theme.of(context).textTheme.headlineSmall),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      FilledButton.icon(
        onPressed: () async {
          await _copyCode(context, view.company.name, code!);
          if (context.mounted) Navigator.pop(context);
        },
        icon: const Icon(Icons.copy_rounded), label: const Text('Copy invitation'),
      ),
    ],
  ));
}

// Branches and departments ----------------------------------------------------

class _BranchesTab extends ConsumerWidget {
  const _BranchesTab({required this.view});
  final _CompanyView view;

  Future<void> _edit(BuildContext context, WidgetRef ref, [Branch? branch]) async {
    final result = await showDialog<(String, String)>(
      context: context, builder: (_) => _BranchDialog(branch: branch),
    );
    if (result == null || !context.mounted) return;
    final (name, location) = result;
    await tryAction(context, () => branch == null
        ? _actions(ref).addBranch(view.company.id, name, location)
        : _actions(ref).updateBranch(branch.id, name, location));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branches = view.workspace.companyBranches(view.company.id);
    final members = view.workspace.membersOfCompany(view.company.id);
    return _TabList(
      header: view.admin ? Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: () => _edit(context, ref), icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Add branch'),
      )) : null,
      children: [
        if (branches.isEmpty)
          const EmptyPanel(icon: Icons.location_city_outlined, title: 'No branches',
            message: 'Branches are your locations or regions. Each person can belong to one.'),
        for (final branch in branches)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.location_on_outlined),
              title: Text(branch.name),
              subtitle: Text([
                if (branch.location.isNotEmpty) branch.location,
                () {
                  final count = members.where((member) => member.branchId == branch.id).length;
                  return '$count ${count == 1 ? 'person' : 'people'}';
                }(),
              ].join(' · ')),
              trailing: view.admin ? _RowMenu(
                label: branch.name,
                onEdit: () => _edit(context, ref, branch),
                onDelete: () async {
                  final confirmed = await confirmAction(context, title: 'Delete ${branch.name}?',
                    message: 'People and projects in this branch stay in the company without a branch.',
                    button: 'Delete branch');
                  if (confirmed && context.mounted) await tryAction(context, () => _actions(ref).deleteBranch(branch.id));
                },
              ) : null,
            ),
          )),
      ],
    );
  }
}

class _BranchDialog extends StatefulWidget {
  const _BranchDialog({this.branch});
  final Branch? branch;

  @override
  State<_BranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends State<_BranchDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.branch?.name ?? '');
  late final _location = TextEditingController(text: widget.branch?.location ?? '');

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, (_name.text.trim(), _location.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.branch == null ? 'New branch' : 'Edit branch'),
    content: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextFormField(
        controller: _name, autofocus: true, maxLength: 80,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Branch name', hintText: 'e.g. Riyadh'),
        validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter a branch name.',
      ),
      const SizedBox(height: 8),
      TextFormField(
        controller: _location, maxLength: 120,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Location or region (optional)', hintText: 'e.g. Saudi Arabia'),
        onFieldSubmitted: (_) => _submit(),
      ),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _submit, child: const Text('Save')),
    ],
  );
}

class _DepartmentsTab extends ConsumerWidget {
  const _DepartmentsTab({required this.view});
  final _CompanyView view;

  Future<void> _edit(BuildContext context, WidgetRef ref, [Department? department]) async {
    final name = await requestText(context,
      title: department == null ? 'New department' : 'Rename department',
      label: 'Department name', submitLabel: 'Save', initial: department?.name ?? '');
    if (name == null || !context.mounted) return;
    await tryAction(context, () => department == null
        ? _actions(ref).addDepartment(view.company.id, name)
        : _actions(ref).renameDepartment(department.id, name));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final departments = view.workspace.companyDepartments(view.company.id);
    final members = view.workspace.membersOfCompany(view.company.id);
    return _TabList(
      header: view.admin ? Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
        onPressed: () => _edit(context, ref), icon: const Icon(Icons.add_rounded), label: const Text('Add department'),
      )) : null,
      children: [
        if (departments.isEmpty)
          const EmptyPanel(icon: Icons.account_tree_outlined, title: 'No departments',
            message: 'Departments are optional, for example Marketing or Engineering.'),
        for (final department in departments)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(department.name),
              subtitle: Text(() {
                final count = members.where((member) => member.departmentId == department.id).length;
                return '$count ${count == 1 ? 'person' : 'people'}';
              }()),
              trailing: view.admin ? _RowMenu(
                label: department.name,
                onEdit: () => _edit(context, ref, department),
                onDelete: () async {
                  final confirmed = await confirmAction(context, title: 'Delete ${department.name}?',
                    message: 'People and projects in this department stay in the company.',
                    button: 'Delete department');
                  if (confirmed && context.mounted) {
                    await tryAction(context, () => _actions(ref).deleteDepartment(department.id));
                  }
                },
              ) : null,
            ),
          )),
      ],
    );
  }
}

class _RowMenu extends StatelessWidget {
  const _RowMenu({required this.label, required this.onEdit, required this.onDelete});

  final String label;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
    tooltip: 'Options for $label',
    onSelected: (edit) => edit ? onEdit() : onDelete(),
    itemBuilder: (context) => const [
      PopupMenuItem(value: true, child: Text('Edit')),
      PopupMenuItem(value: false, child: Text('Delete')),
    ],
  );
}

// Projects --------------------------------------------------------------------

class _ProjectsTab extends StatelessWidget {
  const _ProjectsTab({required this.view});
  final _CompanyView view;

  @override
  Widget build(BuildContext context) {
    final projects = view.workspace.companyProjects(view.company.id);
    final theme = Theme.of(context);
    return _TabList(
      header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Projects in this company that you belong to.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: () => context.push('/projects/new?company=${view.company.id}'),
          icon: const Icon(Icons.add_rounded), label: const Text('New company project'),
        ),
      ]),
      children: [
        if (projects.isEmpty)
          const EmptyPanel(icon: Icons.folder_open_rounded, title: 'No company projects yet'),
        for (final project in projects)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(
            onTap: () => context.push('/projects/${project.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(project.name),
              subtitle: Text([
                if (view.workspace.branch(project.branchId) case final branch?) branch.name,
                if (view.workspace.department(project.departmentId) case final department?) department.name,
                if (project.archived) 'Archived',
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          )),
      ],
    );
  }
}

// Invites ---------------------------------------------------------------------

class _InvitesTab extends ConsumerWidget {
  const _InvitesTab({required this.view});
  final _CompanyView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final companyId = view.company.id;
    final now = DateTime.now();
    final links = view.workspace.companyLinks.where((link) => link.companyId == companyId).toList();
    final invites = view.workspace.companyInvites.where((invite) => invite.companyId == companyId).toList();
    final dates = MaterialLocalizations.of(context);
    return _TabList(
      header: Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
          onPressed: () => _shareNewCode(context, ref, view),
          icon: const Icon(Icons.vpn_key_outlined), label: const Text('New invite code'),
        ),
        OutlinedButton.icon(
          onPressed: () => showDialog<void>(context: context, builder: (_) => _AddPersonDialog(view: view)),
          icon: const Icon(Icons.mail_outline_rounded), label: const Text('Invite by email'),
        ),
      ]),
      children: [
        Text('Invite codes', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (links.isEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('No invite codes.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
        for (final link in links)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.vpn_key_outlined),
              title: SelectableText(link.code),
              subtitle: Text([
                'Joins as ${link.role.label.toLowerCase()}',
                if (link.isExpired(now)) 'Expired'
                else if (link.expiresAt != null) 'Expires ${dates.formatMediumDate(link.expiresAt!.toLocal())}'
                else 'Never expires',
                '${link.uses} ${link.uses == 1 ? 'use' : 'uses'}',
              ].join(' · ')),
              trailing: PopupMenuButton<bool>(
                tooltip: 'Options for invite code',
                onSelected: (copy) async {
                  if (copy) {
                    await _copyCode(context, view.company.name, link.code);
                  } else {
                    final confirmed = await confirmAction(context, title: 'Turn off this code?',
                      message: 'People can no longer join with ${link.code}.', button: 'Turn off');
                    if (confirmed && context.mounted) {
                      await tryAction(context, () => _actions(ref).revokeCompanyLink(link.id));
                    }
                  }
                },
                itemBuilder: (context) => [
                  if (!link.isExpired(now)) const PopupMenuItem(value: true, child: Text('Copy invitation')),
                  const PopupMenuItem(value: false, child: Text('Turn off code')),
                ],
              ),
            ),
          )),
        const SizedBox(height: 12),
        Text('Pending email invitations', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (invites.isEmpty)
          Text('No pending invitations.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
        for (final invite in invites)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.mail_outline_rounded),
              title: Text(invite.email),
              subtitle: Text('${invite.role.label} · waiting for sign-up'),
              trailing: IconButton(
                tooltip: 'Cancel invitation',
                icon: const Icon(Icons.close_rounded),
                onPressed: () async {
                  final confirmed = await confirmAction(context, title: 'Cancel invitation?',
                    message: invite.email, button: 'Cancel invitation');
                  if (confirmed && context.mounted) {
                    await tryAction(context, () => _actions(ref).revokeCompanyInvite(invite.id));
                  }
                },
              ),
            ),
          )),
      ],
    );
  }
}
