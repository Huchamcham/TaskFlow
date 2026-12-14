import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key});

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  bool _archived = false;

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(sessionProvider).value?.id;
    final person = ref.watch(workspaceProvider).asData?.value.person(userId);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Wordmark(),
        actions: [
          IconButton(
            tooltip: 'Search tasks',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Your profile',
            onPressed: () => context.go('/profile'),
            icon: PersonAvatar(person),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: WorkspaceGate(builder: (workspace) => _ProjectsList(
        workspace: workspace,
        archived: _archived,
        chooseArchived: (value) => setState(() => _archived = value),
        onRefresh: ref.read(workspaceProvider.notifier).refresh,
      )),
      floatingActionButton: _archived ? null : FloatingActionButton.extended(
        heroTag: 'create-project',
        onPressed: () => context.push('/projects/new'),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New project'),
      ),
    );
  }
}

class _ProjectsList extends StatelessWidget {
  const _ProjectsList({required this.workspace, required this.archived, required this.chooseArchived, required this.onRefresh});

  final Workspace workspace;
  final bool archived;
  final ValueChanged<bool> chooseArchived;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final projects = workspace.projectsByDate(archived: archived);
    final activeIds = workspace.projectsByDate(archived: false).map((project) => project.id).toSet();
    final activeTasks = workspace.tasks.where((task) => task.parentId == null && activeIds.contains(task.projectId));
    final total = activeTasks.length;
    final completed = activeTasks.where((task) => task.isDone).length;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 100),
        children: [
          Text('Projects', style: theme.textTheme.headlineLarge),
          const SizedBox(height: 14),
          if (total > 0) ...[
            _WorkspaceSummary(active: total - completed, completed: completed, total: total),
            const SizedBox(height: 20),
          ],
          Align(alignment: Alignment.centerLeft, child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Active')),
              ButtonSegment(value: true, label: Text('Archived')),
            ],
            selected: {archived},
            showSelectedIcon: false,
            onSelectionChanged: (selection) => chooseArchived(selection.single),
          )),
          const SizedBox(height: 14),
          if (projects.isEmpty)
            EmptyPanel(
              icon: archived ? Icons.archive_outlined : Icons.folder_open_rounded,
              title: archived ? 'No archived projects' : 'Start your first project',
              message: archived ? 'Projects you archive will appear here.' : 'Create a project to organize your tasks and invite teammates.',
              action: archived ? null : FilledButton.tonal(
                onPressed: () => context.push('/projects/new'), child: const Text('Create project'),
              ),
            ),
          for (final project in projects) ...[
            _ProjectCard(project: project, workspace: workspace),
            const SizedBox(height: 11),
          ],
        ],
      ),
    );
  }
}

class _WorkspaceSummary extends StatelessWidget {
  const _WorkspaceSummary({required this.active, required this.completed, required this.total});

  final int active;
  final int completed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(21),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: dark ? const [Color(0xFF4A3700), Color(0xFF3A2B00)]
              : const [Color(0xFF6E4A00), Color(0xFF946400)],
        )),
        child: Stack(children: [
          Positioned(
            right: -36, top: -62,
            child: ExcludeSemantics(child: Container(
              width: 166, height: 166,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.09), width: 22),
              ),
            )),
          ),
          Padding(
            padding: const EdgeInsets.all(19),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$active ${active == 1 ? 'open task' : 'open tasks'}', style: theme.textTheme.headlineMedium?.copyWith(color: Colors.white)),
              const SizedBox(height: 4),
              Text('$completed of $total completed across active projects', style: const TextStyle(color: Color(0xFFFFF1CC))),
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: completed / total,
                minHeight: 5,
                borderRadius: BorderRadius.circular(16),
                backgroundColor: Colors.white.withValues(alpha: 0.22),
                color: const Color(0xFFFFD54F),
                semanticsLabel: 'Workspace task progress',
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// "Due Jan 15", or "Overdue since Jan 15" in red while tasks are still open.
class _ProjectDue extends StatelessWidget {
  const _ProjectDue({required this.due, required this.open});
  final DateTime due;
  final int open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overdue = open > 0 && due.isBefore(calendarDay(DateTime.now()));
    final color = overdue ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant;
    final date = MaterialLocalizations.of(context).formatShortMonthDay(due);
    return Row(children: [
      Icon(overdue ? Icons.error_outline_rounded : Icons.event_outlined, size: 14, color: color),
      const SizedBox(width: 4),
      Flexible(child: Text(overdue ? 'Overdue since $date' : 'Due $date',
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: overdue ? FontWeight.w600 : null))),
    ]);
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.workspace});

  final Project project;
  final Workspace workspace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = theme.colorScheme;
    final tasks = workspace.projectTasks(project.id);
    final open = tasks.where((task) => !task.isDone).length;
    final members = workspace.projectMembers(project.id).length;
    final placement = workspace.projectPlacement(project);
    final style = project.id.codeUnits.fold(0, (sum, value) => sum + value) % 3;
    final (icon, background, ink) = switch (style) {
      0 => (Icons.folder_open_rounded, palette.primaryContainer, palette.onPrimaryContainer),
      1 => (Icons.layers_outlined, palette.secondaryContainer, palette.onSecondaryContainer),
      _ => (Icons.dashboard_customize_outlined, palette.tertiaryContainer, palette.onTertiaryContainer),
    };
    return SurfaceCard(
      onTap: () => context.push('/projects/${project.id}'),
      child: Row(children: [
        IconBadge(icon, color: background, ink: ink),
        const SizedBox(width: 13),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(project.name, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text('$open open ${open == 1 ? 'task' : 'tasks'}  ·  $members ${members == 1 ? 'member' : 'members'}', style: TextStyle(color: palette.onSurfaceVariant)),
            if (project.dueDate case final due?) ...[
              const SizedBox(height: 2),
              _ProjectDue(due: due, open: open),
            ],
            if (placement != null) ...[
              const SizedBox(height: 2),
              Row(children: [
                Icon(Icons.business_outlined, size: 14, color: palette.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(child: Text(placement, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.onSurfaceVariant))),
              ]),
            ],
          ],
        )),
        Icon(Icons.chevron_right_rounded, color: palette.onSurfaceVariant),
      ]),
    );
  }
}
