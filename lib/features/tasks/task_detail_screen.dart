import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../home/home_preferences.dart';
import '../labels/labels.dart';
import '../auth/auth_repository.dart';
import '../files/task_files.dart';
import 'task_activity.dart';
import 'task_discussion.dart';

class TaskDetailScreen extends StatelessWidget {
  const TaskDetailScreen({super.key, required this.projectId, required this.taskId, this.revealComment});

  final String projectId;
  final String taskId;
  final String? revealComment;

  @override
  Widget build(BuildContext context) => WorkspaceGate(builder: (workspace) {
    final task = workspace.task(taskId);
    if (task == null || task.projectId != projectId) {
      return Scaffold(appBar: AppBar(title: const Text('Task')), body: const Center(child: EmptyPanel(
        icon: Icons.assignment_late_outlined,
        title: 'Task unavailable', message: 'It may have been removed or your access changed.',
      )));
    }
    return _TaskEditor(
      key: ValueKey(taskId), task: task, workspace: workspace,
      revealComment: revealComment,
      onDeleted: () { if (context.mounted) context.go('/projects/$projectId'); },
    );
  });
}

class _TaskEditor extends ConsumerStatefulWidget {
  const _TaskEditor({super.key, required this.task, required this.workspace, required this.onDeleted, this.revealComment});
  final Task task;
  final Workspace workspace;
  final VoidCallback onDeleted;
  final String? revealComment;

  @override
  ConsumerState<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends ConsumerState<_TaskEditor> {
  late final _title = TextEditingController(text: widget.task.title);
  late final _description = TextEditingController(text: widget.task.description);
  final _pending = <String, dynamic>{};
  Json _writing = {};
  Timer? _debounce;
  Future<void>? _inFlight;
  String? _failure;
  bool _deleting = false;
  bool _leaving = false;

  WorkspaceController get _actions => ref.read(workspaceProvider.notifier);

  /// Viewers can read and comment, but every field is read-only for them.
  bool get _readOnly => !widget.workspace.canEdit(widget.task.projectId, ref.read(sessionProvider).value?.id);
  bool get _locked => _deleting || _readOnly;
  bool get _dirty => _pending.isNotEmpty || _writing.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) recordHomeVisit(ref, widget.task.projectId, taskId: widget.task.id);
    });
  }

  @override
  void didUpdateWidget(covariant _TaskEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncText(_title, 'title', oldWidget.task.title, widget.task.title);
    _syncText(_description, 'description', oldWidget.task.description, widget.task.description);
  }

  void _syncText(TextEditingController controller, String field, String before, String after) {
    if (before != after && !_pending.containsKey(field) && !_writing.containsKey(field)) {
      controller.text = after;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  T _field<T>(String field, T value) {
    if (_pending.containsKey(field)) return _pending[field] as T;
    if (_writing.containsKey(field)) return _writing[field] as T;
    return value;
  }

  void _edit(String field, Object? value) {
    setState(() { _pending[field] = value; _failure = null; });
    _scheduleSave();
  }

  void _scheduleSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 480), () => unawaited(_savePending()));
  }

  Future<void> _savePending() async {
    _debounce?.cancel();
    if (_inFlight != null) return _inFlight!;
    if (_pending.isEmpty || _deleting) return;
    if (_pending['title'] == '') {
      setState(() => _failure = 'Enter a task title.');
      return;
    }
    final patch = Map<String, dynamic>.of(_pending);
    setState(() {
      _pending.clear();
      _writing = patch;
      _failure = null;
    });
    final save = _write(patch);
    _inFlight = save;
    await save;
  }

  Future<void> _write(Json patch) async {
    try {
      await _actions.updateTask(widget.task.id, patch);
    } catch (error) {
      if (!mounted) return;
      final newer = Map<String, dynamic>.of(_pending);
      setState(() {
        _pending.addAll(patch);
        _pending.addAll(newer);
        _failure = friendlyError(error);
      });
    } finally {
      _inFlight = null;
      if (mounted) {
        setState(() => _writing = {});
        if (_pending.isNotEmpty && _failure == null && !_deleting) _scheduleSave();
      }
    }
  }

  Future<void> _attemptLeave() async {
    if (_leaving || _deleting) return;
    _leaving = true;
    FocusScope.of(context).unfocus();
    do {
      await _savePending();
    } while (mounted && _pending.isNotEmpty && _failure == null);
    if (!mounted) return;
    if (_dirty) {
      final discard = await confirmAction(context,
        title: 'Leave without saving?', message: 'Some edits are still unsaved.', button: 'Discard edits');
      if (!mounted) return;
      if (!discard) { _leaving = false; return; }
      _debounce?.cancel();
      setState(() => _pending.clear());
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && ModalRoute.isCurrentOf(context) == true) context.pop();
  }

  Future<void> _pickDueDate() async {
    final today = calendarDay(DateTime.now());
    final due = parseDate(_field('due_date', widget.task.dueDate == null ? null : dateKey(widget.task.dueDate!)));
    final first = DateTime(1900);
    final last = DateTime(2200, 12, 31);
    final selected = await showDatePicker(context: context,
      initialDate: due != null && !due.isBefore(first) && !due.isAfter(last) ? due : today,
      firstDate: first, lastDate: last,
    );
    if (mounted && selected != null) _edit('due_date', dateKey(selected));
  }

  Future<void> _move() async {
    final task = widget.task;
    final sections = widget.workspace.projectSections(task.projectId);
    final destination = await showModalBottomSheet<String>(context: context, useSafeArea: true,
      builder: (context) => SafeArea(child: ListView(shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Text('Move task', style: Theme.of(context).textTheme.titleLarge)),
          for (final section in sections)
            ListTile(
              title: Text(section.name),
              leading: Icon(section.id == task.sectionId ? Icons.check_rounded : Icons.view_column_outlined),
              enabled: section.id != task.sectionId,
              onTap: () => Navigator.pop(context, section.id),
            ),
        ],
      )),
    );
    if (mounted && destination != null) {
      await tryAction(context, () => _actions.moveTask(task.id, destination));
    }
  }

  Future<void> _delete() async {
    final confirmed = await confirmAction(context, title: 'Delete task?',
      message: 'This permanently deletes this task and its subtasks and comments.', button: 'Delete task');
    if (!mounted || !confirmed) return;
    final onDeleted = widget.onDeleted;
    _debounce?.cancel();
    setState(() => _deleting = true);
    final deleted = await tryAction(context, () => _actions.deleteTask(widget.task.id));
    if (deleted) { onDeleted(); return; }
    if (mounted) {
      setState(() => _deleting = false);
      if (_pending.isNotEmpty) _scheduleSave();
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final project = widget.workspace.project(task.projectId);
    return PopScope<Object?>(
      canPop: !_dirty && !_deleting,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) unawaited(_attemptLeave()); },
      child: Scaffold(
        appBar: AppBar(title: Text(task.parentId == null ? 'Task details' : 'Subtask'), actions: [
          if (task.parentId == null && !_readOnly) IconButton(tooltip: 'Move task', onPressed: _deleting ? null : _move, icon: const Icon(Icons.drive_file_move_outline)),
          if (!_readOnly) IconButton(tooltip: 'Delete task', onPressed: _deleting ? null : _delete, icon: const Icon(Icons.delete_outline_rounded)),
          const SizedBox(width: 6),
        ]),
        body: SafeArea(child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _editorHeading(project?.name ?? 'Project'),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('task-title'), controller: _title, enabled: !_locked,
              maxLength: 160, maxLines: 2, minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: 'Task title', counterText: '', errorText: _pending['title'] == '' ? 'Enter a task title.' : null),
              onChanged: (value) => _edit('title', value.trim()),
            ),
            const SizedBox(height: 11),
            TextField(
              key: const ValueKey('task-description'), controller: _description, enabled: !_locked,
              maxLength: 4000, minLines: 3, maxLines: 7,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Description', alignLabelWithHint: true, counterText: ''),
              onChanged: (value) => _edit('description', value),
            ),
            const SizedBox(height: 14),
            _properties(),
            const SizedBox(height: 14),
            _labels(),
            const SizedBox(height: 20),
            TaskFilesSection(task: task, workspace: widget.workspace),
            if (task.parentId == null) ...[
              const SizedBox(height: 23),
              SubtaskList(task: task, workspace: widget.workspace, readOnly: _readOnly),
            ],
            const SizedBox(height: 23),
            TaskDiscussion(task: task, workspace: widget.workspace, reveal: widget.revealComment),
            const SizedBox(height: 16),
            TaskActivityList(task: task, workspace: widget.workspace),
          ]),
        )),
      ),
    );
  }

  Widget _editorHeading(String projectName) {
    final theme = Theme.of(context);
    return Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(projectName, style: theme.textTheme.titleMedium),
      if (_deleting || _dirty || _failure != null)
        Semantics(liveRegion: true, child: Text(
          _deleting ? 'Deleting…' : _failure ?? 'Saving…',
          style: TextStyle(color: _failure == null ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error),
        ))
      else
        Semantics(liveRegion: true, child: Text('Saved', style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
      if (_failure != null && _pending['title'] != '')
        TextButton(onPressed: _savePending, child: const Text('Retry save')),
    ]);
  }

  Widget _labels() {
    final labels = widget.workspace.labelsOfTask(widget.task.id);
    void open() => showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (_) => TaskLabelsSheet(task: widget.task),
    );
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final label in labels) LabelChip(label),
      labels.isEmpty
          ? OutlinedButton.icon(onPressed: _locked ? null : open, icon: const Icon(Icons.label_outline_rounded), label: const Text('Add labels'))
          : IconButton(tooltip: 'Edit labels', onPressed: _locked ? null : open, icon: const Icon(Icons.edit_outlined)),
    ]);
  }

  Widget _properties() {
    final task = widget.task;
    final people = widget.workspace.assignablePeople(task.projectId);
    final assignee = _field<String?>('assignee_id', task.assigneeId);
    final selectedAssignee = people.any((person) => person.id == assignee) ? assignee! : '';
    final priority = Priority.values.byName(_field('priority', task.priority.name));
    final status = TaskStatus.fromKey(_field('status', task.status.key));
    final due = parseDate(_field('due_date', task.dueDate == null ? null : dateKey(task.dueDate!)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DropdownButtonFormField<String>(
        key: ValueKey('assignee-$selectedAssignee'), initialValue: selectedAssignee, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Assignee'),
        items: [const DropdownMenuItem(value: '', child: Text('Unassigned')),
          for (final person in people) DropdownMenuItem(value: person.id, child: Text(
            person.displayName, overflow: TextOverflow.ellipsis,
          )),
        ],
        onChanged: _locked ? null : (id) => _edit('assignee_id', id == '' ? null : id),
      ),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, constraints) {
        final fields = [
          DropdownButtonFormField<Priority>(
            key: ValueKey(priority), initialValue: priority, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Priority'),
            items: [for (final item in Priority.values) DropdownMenuItem(value: item, child: Text(item.label))],
            onChanged: _locked ? null : (item) { if (item != null) _edit('priority', item.name); },
          ),
          DropdownButtonFormField<TaskStatus>(
            key: ValueKey(status), initialValue: status, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Status'),
            items: [
              for (final item in TaskStatus.values)
                // In review is reached with Submit for review, not picked here.
                DropdownMenuItem(
                  value: item,
                  enabled: item != TaskStatus.inReview || status == TaskStatus.inReview,
                  child: Text(item.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _locked ? null : (item) { if (item != null) _edit('status', item.key); },
          ),
        ];
        final narrow = constraints.maxWidth < 310 || MediaQuery.textScalerOf(context).scale(14) > 19;
        return narrow ? Column(children: [fields.first, const SizedBox(height: 12), fields.last])
            : Row(children: [Expanded(child: fields.first), const SizedBox(width: 12), Expanded(child: fields.last)]);
      }),
      const SizedBox(height: 12),
      Wrap(spacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
        OutlinedButton.icon(
          onPressed: _locked ? null : _pickDueDate,
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text(due == null ? 'Set due date' : 'Due ${MaterialLocalizations.of(context).formatMediumDate(due)}'),
        ),
        if (due != null) IconButton(tooltip: 'Clear due date', onPressed: _locked ? null : () => _edit('due_date', null), icon: const Icon(Icons.close_rounded)),
      ]),
      if (task.parentId == null) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: ValueKey('repeat-${_field<String?>('recurrence', task.recurrence?.name) ?? ''}'),
          initialValue: _field<String?>('recurrence', task.recurrence?.name) ?? '',
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Repeat',
            prefixIcon: const Icon(Icons.repeat_rounded),
            helperText: _field<String?>('recurrence', task.recurrence?.name) == null
                ? null
                : 'Completing this task creates the next one.',
          ),
          items: [
            const DropdownMenuItem(value: '', child: Text('Does not repeat')),
            for (final rule in Recurrence.values) DropdownMenuItem(value: rule.name, child: Text(rule.label)),
          ],
          onChanged: _locked ? null : (value) => _edit('recurrence', value == null || value.isEmpty ? null : value),
        ),
      ],
    ]);
  }
}
