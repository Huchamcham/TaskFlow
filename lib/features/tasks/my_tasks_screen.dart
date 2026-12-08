import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';
import 'task_tile.dart';

class MyTasksScreen extends ConsumerWidget {
  const MyTasksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(sessionProvider).value?.id;
    final actions = ref.read(workspaceProvider.notifier);
    return Scaffold(
    bottomNavigationBar: const WorkspaceTabs(selected: WorkspaceTab.tasks),
      appBar: AppBar(title: const Text('My Tasks'), actions: [
        IconButton(tooltip: 'Calendar', onPressed: () => context.push('/calendar'), icon: const Icon(Icons.calendar_month_outlined)),
        IconButton(tooltip: 'Search tasks', onPressed: () => context.push('/search'), icon: const Icon(Icons.search_rounded)),
        const SizedBox(width: 8),
      ]),
      body: WorkspaceGate(builder: (workspace) {
        final today = calendarDay(DateTime.now());
        final groups = <String, List<Task>>{'Overdue': [], 'Due today': [], 'Upcoming': [], 'No due date': []};
        final projects = {for (final project in workspace.projects) if (!project.archived) project.id: project.name};
        final assigned = workspace.tasks.where((task) => userId != null && task.assigneeId == userId && !task.isDone && projects.containsKey(task.projectId));
        for (final task in assigned) {
          final due = task.dueDate;
          final group = due == null ? 'No due date' : due.isBefore(today) ? 'Overdue' : due == today ? 'Due today' : 'Upcoming';
          groups[group]!.add(task);
        }
        for (final items in groups.values) {
          items.sort((a, b) => a.dueDate == null || b.dueDate == null
              ? a.title.toLowerCase().compareTo(b.title.toLowerCase()) : a.dueDate!.compareTo(b.dueDate!));
        }
        return RefreshIndicator(onRefresh: actions.refresh, child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (assigned.isEmpty) const EmptyPanel(icon: Icons.task_alt_rounded, title: 'You’re all caught up', message: 'Open tasks assigned to you will appear here.'),
            for (final entry in groups.entries.where((entry) => entry.value.isNotEmpty)) ...[
              Padding(padding: const EdgeInsets.only(bottom: 7, top: 11), child: Text(entry.key, style: Theme.of(context).textTheme.titleMedium)),
              for (final task in entry.value)
                Padding(padding: const EdgeInsets.only(bottom: 7), child: TaskTile(
                  task: task, workspace: workspace, projectName: projects[task.projectId],
                  onOpen: () => context.push('/projects/${task.projectId}/tasks/${task.id}'),
                  onToggle: (done) => tryAction(context, () => actions.toggleTask(task.id, done)),
                )),
            ],
          ],
        ));
      }),
    );
  }
}
