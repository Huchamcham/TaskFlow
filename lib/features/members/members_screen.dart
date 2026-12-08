import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class MembersScreen extends ConsumerWidget {
  const MembersScreen({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(sessionProvider).value?.id;
    final demo = ref.watch(authRepositoryProvider).isDemo;
    return Scaffold(
      appBar: AppBar(title: const Text('Project members')),
      body: WorkspaceGate(builder: (workspace) {
        final project = workspace.project(projectId);
        if (project == null || userId == null) {
          return const Center(child: EmptyPanel(icon: Icons.group_off_outlined, title: 'Project unavailable'));
        }
        return _MembersList(project: project, workspace: workspace, userId: userId, demo: demo);
      }),
    );
  }
}

class _MembersList extends ConsumerWidget {
  const _MembersList({required this.project, required this.workspace, required this.userId, required this.demo});

  final Project project;
  final Workspace workspace;
  final String userId;
  final bool demo;

  bool get _owner => userId == project.ownerId;

  Future<void> _remove(BuildContext context, WidgetRef ref, Membership member) async {
    final self = member.userId == userId;
    final person = workspace.person(member.userId);
    final confirmed = await confirmAction(context,
      title: self ? 'Leave ${project.name}?' : 'Remove ${person?.displayName ?? 'this teammate'}?',
      message: self ? 'You’ll lose access and your assignments will be cleared.' : 'They’ll lose access and their assignments in this project will be cleared.',
      button: self ? 'Leave project' : 'Remove member',
    );
    if (!context.mounted || !confirmed) return;
    final router = GoRouter.of(context);
    final removed = await tryAction(context, () => ref.read(workspaceProvider.notifier).removeMember(project.id, member.userId));
    if (self && removed) router.go('/projects');
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, ProjectInvite invite) async {
    final confirmed = await confirmAction(context, title: 'Cancel invitation?', message: invite.email, button: 'Cancel invite');
    if (context.mounted && confirmed) {
      await tryAction(context, () => ref.read(workspaceProvider.notifier).revokeInvite(invite.id));
    }
  }

  Future<void> _copy(BuildContext context, ProjectInvite invite) async {
    final copied = await tryAction(context, () => Clipboard.setData(ClipboardData(text:
      'Join ${project.name} on TaskFlow. Create an account and confirm ${invite.email} to get access to the project.',
    )));
    if (copied && context.mounted) showNotice(context, 'Invitation text copied.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final members = workspace.projectMembers(project.id);
    final invites = workspace.invites.where((invite) => invite.projectId == project.id).toList();
    return RefreshIndicator(
      onRefresh: ref.read(workspaceProvider.notifier).refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Text(project.name, style: theme.textTheme.headlineMedium),
          const SizedBox(height: 6),
          Text('${members.length} ${members.length == 1 ? 'person' : 'people'}', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          if (workspace.company(project.companyId) case final company?) ...[
            const SizedBox(height: 6),
            Text('Everyone in ${company.name} can also open this project and add tasks.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 16),
          if (_owner) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                onPressed: () => showDialog<void>(context: context, builder: (_) => _InviteDialog(projectId: project.id, demo: demo)),
                icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Invite by email'),
              ),
              if (workspace.company(project.companyId) case final company?)
                OutlinedButton.icon(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context, useSafeArea: true, isScrollControlled: true,
                    builder: (_) => _CompanyPicker(project: project, company: company),
                  ),
                  icon: const Icon(Icons.business_outlined),
                  label: Text('Add from ${company.name}', overflow: TextOverflow.ellipsis),
                ),
            ]),
            const SizedBox(height: 16),
          ],
          for (final member in members)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SurfaceCard(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4), child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: PersonAvatar(workspace.person(member.userId), radius: 17),
                title: Text(workspace.person(member.userId)?.displayName ?? 'Teammate'),
                subtitle: Text(member.role == ProjectRole.viewer
                    ? 'Viewer · can see and comment'
                    : member.role.label),
                trailing: _owner && !member.isOwner ? PopupMenuButton<String>(
                  tooltip: 'Options for ${workspace.person(member.userId)?.displayName ?? 'teammate'}',
                  onSelected: (action) => action == 'remove'
                      ? _remove(context, ref, member)
                      : tryAction(context, () => ref.read(workspaceProvider.notifier).setProjectRole(
                          project.id, member.userId, action == 'viewer' ? ProjectRole.viewer : ProjectRole.member)),
                  itemBuilder: (context) => [
                    if (member.role == ProjectRole.viewer)
                      const PopupMenuItem(value: 'member', child: Text('Make member (can edit)'))
                    else
                      const PopupMenuItem(value: 'viewer', child: Text('Make viewer (see and comment)')),
                    const PopupMenuItem(value: 'remove', child: Text('Remove from project')),
                  ],
                ) : null,
              )),
            ),
          if (!_owner && members.any((member) => member.userId == userId))
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
              onPressed: () => _remove(context, ref, members.firstWhere((member) => member.userId == userId)),
              icon: const Icon(Icons.logout_rounded), label: const Text('Leave project'),
            )),
          if (_owner && invites.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Pending invitations', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final invite in invites)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: SurfaceCard(child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.mail_outline_rounded),
                title: Text(invite.email),
                subtitle: const Text('Waiting for email confirmation'),
                trailing: PopupMenuButton<bool>(
                  tooltip: 'Invitation options',
                  onSelected: (copy) async {
                    if (copy) { await _copy(context, invite); }
                    else { await _cancel(context, ref, invite); }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: true, child: Text('Copy invitation text')),
                    PopupMenuItem(value: false, child: Text('Cancel invitation')),
                  ],
                ),
              ))),
          ],
        ],
      ),
    );
  }
}

class _InviteDialog extends ConsumerStatefulWidget {
  const _InviteDialog({required this.projectId, required this.demo});
  final String projectId;
  final bool demo;

  @override
  ConsumerState<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends ConsumerState<_InviteDialog> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  bool _busy = false;
  String? _error;
  ProjectRole _role = ProjectRole.member;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await ref.read(workspaceProvider.notifier).inviteAs(widget.projectId, _email.text.trim().toLowerCase(), _role);
      if (!mounted) return;
      showNotice(context, switch (result) {
        'added' => 'Teammate added to the project.',
        'already_member' => 'This teammate already belongs to the project.',
        _ => 'Invitation saved. You can copy the invitation text from Pending invitations.',
      });
      Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() { _busy = false; _error = friendlyError(error); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Invite a teammate'),
    content: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(widget.demo
          ? 'Use a demo teammate such as sam@taskflow.example, or save a sample invitation.'
          : 'Existing accounts join immediately. For a new account, share the saved invitation with your teammate.'),
      const SizedBox(height: 12),
      TextFormField(
        controller: _email, enabled: !_busy, maxLength: 254, autofocus: true,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(labelText: 'Teammate’s email', counterText: ''),
        validator: (value) => validEmail(value ?? '') ? null : 'Enter a valid email address.',
        onFieldSubmitted: (_) => _invite(),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<ProjectRole>(
        initialValue: _role, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Role'),
        items: const [
          DropdownMenuItem(value: ProjectRole.member, child: Text('Member: can add and edit tasks')),
          DropdownMenuItem(value: ProjectRole.viewer, child: Text('Viewer: can see and comment')),
        ],
        onChanged: _busy ? null : (role) => setState(() => _role = role ?? _role),
      ),
      if (_error != null) ...[
        const SizedBox(height: 10),
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    ])),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _invite, child: Text(_busy ? 'Saving…' : 'Invite')),
    ],
  );
}

/// Lists people in the project's company who are not in the project yet.
class _CompanyPicker extends ConsumerWidget {
  const _CompanyPicker({required this.project, required this.company});

  final Project project;
  final Company company;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(workspaceProvider).asData?.value;
    if (workspace == null) return const SizedBox(height: 120, child: LoadingRows());
    final inProject = workspace.projectMembers(project.id).map((member) => member.userId).toSet();
    final candidates = workspace.membersOfCompany(company.id)
        .where((member) => !inProject.contains(member.userId))
        .toList();
    final theme = Theme.of(context);
    return SafeArea(child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        Text('Add from ${company.name}', style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        if (candidates.isEmpty)
          Text('Everyone in ${company.name} is already in this project.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
        for (final member in candidates)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: PersonAvatar(workspace.person(member.userId), radius: 17),
            title: Text(workspace.person(member.userId)?.displayName ?? 'Teammate'),
            subtitle: Text([
              if (member.jobTitle.isNotEmpty) member.jobTitle,
              if (workspace.branch(member.branchId) case final branch?) branch.name,
              if (workspace.department(member.departmentId) case final department?) department.name,
            ].join(' · ')),
            trailing: PopupMenuButton<ProjectRole>(
              tooltip: 'Add to project',
              icon: const Icon(Icons.add_circle_outline_rounded),
              onSelected: (role) => tryAction(context,
                () => ref.read(workspaceProvider.notifier).addProjectMember(project.id, member.userId, role: role)),
              itemBuilder: (context) => const [
                PopupMenuItem(value: ProjectRole.member, child: Text('Add as member (can edit)')),
                PopupMenuItem(value: ProjectRole.viewer, child: Text('Add as viewer (see and comment)')),
              ],
            ),
          ),
      ],
    ));
  }
}
