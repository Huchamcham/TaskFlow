import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

/// A task's history: who changed what, and when.
class TaskActivityList extends ConsumerWidget {
  const TaskActivityList({super.key, required this.task, required this.workspace});

  final Task task;
  final Workspace workspace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final userId = ref.watch(sessionProvider).value?.id;
    final activity = ref.watch(taskActivityProvider(task.id));
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: PageStorageKey('activity-${task.id}'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: Text('Activity', style: theme.textTheme.titleLarge),
        subtitle: activity.asData == null ? null : Text(
          '${activity.asData!.value.length} ${activity.asData!.value.length == 1 ? 'change' : 'changes'}',
        ),
        children: [
          activity.when(
            loading: () => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
            error: (_, _) => Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => ref.invalidate(taskActivityProvider(task.id)),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Could not load activity. Retry'),
            )),
            data: (entries) => entries.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('No changes recorded yet.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                  )
                : Column(children: [
                    for (final entry in entries) _ActivityRow(entry: entry, workspace: workspace, userId: userId),
                  ]),
          ),
        ],
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.entry, required this.workspace, required this.userId});

  final ActivityEntry entry;
  final Workspace workspace;
  final String? userId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final local = entry.time.toLocal();
    final when = '${localizations.formatShortMonthDay(local)}, ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
    final actor = entry.actorId == userId
        ? 'You'
        : workspace.person(entry.actorId)?.displayName ?? 'Someone';
    final (icon, text) = describeActivity(entry, workspace, localizations);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: actor, style: const TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: ' $text'),
          ])),
          Text(when, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ])),
      ]),
    );
  }
}

/// An icon and a sentence (without the actor) for one history entry.
(IconData, String) describeActivity(ActivityEntry entry, Workspace workspace, MaterialLocalizations localizations) {
  final detail = entry.detail;
  String? date(Object? value) {
    final parsed = value is String ? DateTime.tryParse(value) : null;
    return parsed == null ? null : localizations.formatMediumDate(parsed);
  }

  return switch (entry.kind) {
    'created' => (Icons.add_task_rounded, 'created this task'),
    'renamed' => (Icons.title_rounded, 'renamed it to "${detail['to'] ?? ''}"'),
    'described' => (Icons.notes_rounded, 'updated the description'),
    'status' => (Icons.flag_outlined, 'marked it ${_status(detail['to'])}'),
    'assigned' => (Icons.person_outline_rounded, detail['to'] == null
        ? 'unassigned it'
        : 'assigned it to ${workspace.person(detail['to'] as String?)?.displayName ?? 'a teammate'}'),
    'due' => (Icons.event_outlined, detail['to'] == null
        ? 'removed the due date'
        : 'set the due date to ${date(detail['to'])}'),
    'priority' => (Icons.low_priority_rounded, 'set priority to ${_capitalized(detail['to'])}'),
    'moved' => (Icons.drive_file_move_outline, 'moved it to ${detail['to'] ?? 'another section'}'),
    'commented' => (Icons.chat_bubble_outline_rounded, 'commented'),
    'labeled' => (Icons.label_outline_rounded, 'added the label "${detail['label'] ?? ''}"'),
    'unlabeled' => (Icons.label_off_outlined, 'removed the label "${detail['label'] ?? ''}"'),
    'recurrence' => (Icons.repeat_rounded, detail['to'] == null
        ? 'stopped it repeating'
        : 'set it to repeat ${Recurrence.fromKey(detail['to'] as String?)?.label.toLowerCase() ?? ''}'),
    'repeated' => (Icons.event_repeat_rounded, 'completed it, and the next one is due ${date(detail['due']) ?? 'soon'}'),
    _ => (Icons.history_rounded, 'changed this task'),
  };
}

String _status(Object? key) => TaskStatus.values.where((status) => status.key == key).firstOrNull?.label.toLowerCase() ?? 'updated';

String _capitalized(Object? value) {
  final text = '${value ?? ''}';
  return text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';
}
