import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../tasks/task_filter.dart';
import '../tasks/task_tile.dart';

/// Searches and filters tasks across every active project.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  TaskFilter _filter = const TaskFilter();

  Future<void> _openFilters(Workspace workspace) async {
    final activeIds = workspace.projectsByDate(archived: false).map((project) => project.id).toSet();
    final peopleIds = workspace.memberships
        .where((member) => activeIds.contains(member.projectId))
        .map((member) => member.userId)
        .toSet();
    final people = workspace.people.where((person) => peopleIds.contains(person.id)).toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    final labels = workspace.labels.where((label) => activeIds.contains(label.projectId)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final result = await showTaskFilterSheet(context, filter: _filter, people: people, labels: labels);
    if (result != null && mounted) setState(() => _filter = result);
  }

  @override
  Widget build(BuildContext context) {
    final actions = ref.read(workspaceProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: WorkspaceGate(builder: (workspace) {
        final theme = Theme.of(context);
        final projects = {for (final project in workspace.projectsByDate(archived: false)) project.id: project};
        final results = _filter.isEmpty ? <Task>[] : workspace.tasks
            .where((task) => projects.containsKey(task.projectId) && _filter.matches(task, workspace))
            .toList()
          ..sort((a, b) {
            if (a.isDone != b.isDone) return a.isDone ? 1 : -1;
            final aDue = a.dueDate, bDue = b.dueDate;
            if (aDue != null && bDue != null) return aDue.compareTo(bDue);
            if (aDue != null || bDue != null) return aDue == null ? 1 : -1;
            return a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: TaskSearchBar(
              filter: _filter,
              autofocus: true,
              hint: 'Search titles, descriptions, labels',
              onChanged: (filter) => setState(() => _filter = filter),
              onOpenFilters: () => _openFilters(workspace),
            ),
          ),
          Expanded(child: _filter.isEmpty
            ? const Center(child: EmptyPanel(
                icon: Icons.manage_search_rounded,
                title: 'Find any task',
                message: 'Type a few words, or use filters to see tasks by assignee, due date, priority, status, or label.',
              ))
            : results.isEmpty
              ? const Center(child: EmptyPanel(icon: Icons.search_off_rounded, title: 'No matching tasks',
                  message: 'Try fewer words or clear some filters.'))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  children: [
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(
                      '${results.length} ${results.length == 1 ? 'task' : 'tasks'}',
                      style: theme.textTheme.labelLarge,
                    )),
                    for (final task in results)
                      Padding(padding: const EdgeInsets.only(bottom: 7), child: TaskTile(
                        key: ValueKey(task.id),
                        task: task,
                        workspace: workspace,
                        projectName: [
                          projects[task.projectId]!.name,
                          if (workspace.task(task.parentId ?? '') case final parent?) 'Subtask of ${parent.title}',
                        ].join(' · '),
                        onOpen: () => context.push('/projects/${task.projectId}/tasks/${task.id}'),
                        onToggle: (done) => tryAction(context, () => actions.toggleTask(task.id, done)),
                      )),
                  ],
                )),
        ]);
      }),
    );
  }
}
