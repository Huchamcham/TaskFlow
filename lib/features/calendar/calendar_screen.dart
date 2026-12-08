import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';
import 'task_calendar.dart';

/// Tasks with due dates across every active project, on a month calendar.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  bool _mine = true;

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(sessionProvider).value?.id;
    final actions = ref.read(workspaceProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('Calendar')),
      body: WorkspaceGate(builder: (workspace) {
        final active = workspace.projectsByDate(archived: false).map((project) => project.id).toSet();
        final tasks = workspace.tasks
            .where((task) => active.contains(task.projectId) && (!_mine || task.assigneeId == userId))
            .toList();
        return TaskCalendar(
          tasks: tasks,
          workspace: workspace,
          showProject: true,
          header: Wrap(spacing: 8, children: [
            ChoiceChip(label: const Text('My tasks'), selected: _mine, onSelected: (_) => setState(() => _mine = true)),
            ChoiceChip(label: const Text('Everyone'), selected: !_mine, onSelected: (_) => setState(() => _mine = false)),
          ]),
          onOpen: (task) => context.push('/projects/${task.projectId}/tasks/${task.id}'),
          onToggle: (task, done) => tryAction(context, () => actions.toggleTask(task.id, done)),
        );
      }),
    );
  }
}
