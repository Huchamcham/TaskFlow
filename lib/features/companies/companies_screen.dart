import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class CompaniesScreen extends ConsumerWidget {
  const CompaniesScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = await requestText(context, title: 'New company', label: 'Company name', submitLabel: 'Create company');
    if (name == null || !context.mounted) return;
    String? id;
    final created = await tryAction(context, () async {
      id = await ref.read(workspaceProvider.notifier).createCompany(name);
    });
    if (created && id != null && context.mounted) context.push('/companies/$id');
  }

  Future<void> _join(BuildContext context, WidgetRef ref) async {
    final code = await requestText(
      context, title: 'Join a company', label: 'Invite code', submitLabel: 'Join', limit: 40,
    );
    if (code == null || !context.mounted) return;
    String? id;
    final joined = await tryAction(context, () async {
      id = await ref.read(workspaceProvider.notifier).joinCompany(code);
    });
    if (joined && id != null && context.mounted) context.push('/companies/$id');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(sessionProvider).value?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Companies'), actions: [
        TextButton.icon(
          onPressed: () => _join(context, ref),
          icon: const Icon(Icons.vpn_key_outlined),
          label: const Text('Join with a code'),
        ),
        const SizedBox(width: 8),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'create-company',
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_business_outlined),
        label: const Text('New company'),
      ),
      body: WorkspaceGate(builder: (workspace) {
        final companies = workspace.companiesByName();
        return RefreshIndicator(
          onRefresh: ref.read(workspaceProvider.notifier).refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
            children: [
              Text(
                'Group people by branch and department, and share projects across your team. Companies are optional.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              if (companies.isEmpty)
                EmptyPanel(
                  icon: Icons.business_outlined,
                  title: 'No companies yet',
                  message: 'Create one for your team, or join with an invite code from a colleague.',
                  action: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                    FilledButton.tonal(onPressed: () => _create(context, ref), child: const Text('Create company')),
                    OutlinedButton(onPressed: () => _join(context, ref), child: const Text('Join with a code')),
                  ]),
                ),
              for (final company in companies) ...[
                _CompanyCard(company: company, workspace: workspace, userId: userId),
                const SizedBox(height: 11),
              ],
            ],
          ),
        );
      }),
    );
  }
}

class _CompanyCard extends StatelessWidget {
  const _CompanyCard({required this.company, required this.workspace, required this.userId});

  final Company company;
  final Workspace workspace;
  final String? userId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = workspace.membersOfCompany(company.id).length;
    final branches = workspace.companyBranches(company.id).length;
    final role = workspace.companyRole(company.id, userId);
    return SurfaceCard(
      onTap: () => context.push('/companies/${company.id}'),
      child: Row(children: [
        IconBadge(Icons.business_rounded, color: theme.colorScheme.secondaryContainer, ink: theme.colorScheme.onSecondaryContainer),
        const SizedBox(width: 13),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(company.name, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(
            [
              if (role != null) role.label,
              '$people ${people == 1 ? 'person' : 'people'}',
              '$branches ${branches == 1 ? 'branch' : 'branches'}',
            ].join('  ·  '),
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ])),
        Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
      ]),
    );
  }
}
