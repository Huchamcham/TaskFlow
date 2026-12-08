import 'package:material_ui/material_ui.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../labels/labels.dart';

class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key, required this.task, required this.workspace,
    required this.onOpen, required this.onToggle, this.projectName,
  });

  final Task task;
  final Workspace workspace;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;
  final String? projectName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = workspace.subtasks(task.id);
    final person = workspace.person(task.assigneeId);
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(0, 8, 12, 9),
      onTap: onOpen,
      child: Row(children: [
        Checkbox(
          value: task.isDone,
          semanticLabel: 'Complete ${task.title}',
          onChanged: (value) => onToggle(value ?? false),
        ),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(task.title, style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w700,
              decoration: task.isDone ? TextDecoration.lineThrough : null,
              color: task.isDone ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.onSurface,
            ), maxLines: 3, overflow: TextOverflow.ellipsis),
            if (projectName != null)
              Text(projectName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (task.status == TaskStatus.inReview)
                _MetaLabel(icon: Icons.rate_review_outlined, label: 'In review', color: theme.colorScheme.tertiary),
              PriorityLabel(priority: task.priority),
              if (task.dueDate != null) DueLabel(date: task.dueDate!, completed: task.isDone),
              if (children.isNotEmpty)
                _MetaLabel(icon: Icons.checklist_rounded, label: '${children.where((child) => child.isDone).length}/${children.length}'),
              if (task.recurrence != null)
                _MetaLabel(icon: Icons.repeat_rounded, label: task.recurrence!.label),
              for (final label in workspace.labelsOfTask(task.id)) LabelChip(label, dense: true),
            ]),
          ],
        )),
        if (person != null) ...[
          const SizedBox(width: 8),
          Tooltip(message: person.displayName, child: PersonAvatar(person, radius: 14)),
        ],
      ]),
    );
  }
}

class DueLabel extends StatelessWidget {
  const DueLabel({super.key, required this.date, required this.completed});
  final DateTime date;
  final bool completed;

  @override
  Widget build(BuildContext context) {
    final today = calendarDay(DateTime.now());
    final overdue = !completed && date.isBefore(today);
    final localizations = MaterialLocalizations.of(context);
    final label = date == today ? 'Today' : localizations.formatShortMonthDay(date);
    final colors = Theme.of(context).colorScheme;
    return _MetaLabel(
      icon: overdue ? Icons.event_busy_outlined : Icons.event_outlined,
      label: overdue ? 'Overdue · $label' : label,
      color: overdue ? colors.error : null,
    );
  }
}

class PriorityLabel extends StatelessWidget {
  const PriorityLabel({super.key, required this.priority});
  final Priority priority;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, color) = switch (priority) {
      Priority.high => (Icons.keyboard_double_arrow_up_rounded, colors.error),
      Priority.medium => (Icons.drag_handle_rounded, colors.onSurfaceVariant),
      Priority.low => (Icons.keyboard_arrow_down_rounded, colors.onSurfaceVariant),
    };
    return _MetaLabel(icon: icon, color: color, label: priority.label);
  }
}

class _MetaLabel extends StatelessWidget {
  const _MetaLabel({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = color ?? theme.colorScheme.onSurfaceVariant;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 15, color: ink),
      const SizedBox(width: 3),
      Flexible(child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: ink))),
    ]);
  }
}
