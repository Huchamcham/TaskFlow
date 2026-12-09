import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui.dart';
import '../assistant/assistant_screen.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';
import '../home/home_preferences.dart';

class SubtaskList extends ConsumerWidget {
  const SubtaskList({super.key, required this.task, required this.workspace, this.readOnly = false});

  final Task task;
  final Workspace workspace;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final subtasks = workspace.subtasks(task.id);
    final done = subtasks.where((task) => task.isDone).length;
    final actions = ref.read(workspaceProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Subtasks', style: theme.textTheme.titleLarge),
            if (subtasks.isNotEmpty)
              Text(
                '$done of ${subtasks.length} complete',
                style: theme.textTheme.labelMedium,
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (subtasks.isNotEmpty)
          SurfaceCard(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
            child: Column(
              children: [
                for (final child in subtasks)
                  Row(
                    key: ValueKey(child.id),
                    children: [
                      Checkbox(
                        value: child.isDone,
                        semanticLabel: 'Complete ${child.title}',
                        onChanged: readOnly ? null : (done) => tryAction(
                          context,
                          () => actions.toggleTask(child.id, done ?? false),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Text(
                            child.title,
                            style: TextStyle(
                              decoration: child.isDone
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                      ),
                      if (!readOnly) IconButton(
                        tooltip: 'Delete ${child.title}',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () async {
                          final remove = await confirmAction(
                            context,
                            title: 'Delete subtask?',
                            message: child.title,
                            button: 'Delete subtask',
                          );
                          if (context.mounted && remove) {
                            await tryAction(
                              context,
                              () => actions.deleteTask(child.id),
                            );
                          }
                        },
                      ),
                    ],
                  ),
              ],
            ),
          ),
        if (!readOnly) Wrap(spacing: 4, children: [
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add subtask'),
            onPressed: () async {
              final title = await requestText(
                context,
                title: 'New subtask',
                label: 'Subtask title',
                submitLabel: 'Add subtask',
                limit: 160,
              );
              if (context.mounted && title != null) {
                await tryAction(
                  context,
                  () => actions.addTask(
                    projectId: task.projectId,
                    title: title,
                    parentId: task.id,
                  ),
                );
              }
            },
          ),
          TextButton.icon(
            icon: const Icon(Icons.auto_awesome_rounded),
            label: const Text('Suggest subtasks'),
            onPressed: () => showSubtaskSuggestions(context, task),
          ),
        ]),
      ],
    );
  }
}

class TaskDiscussion extends ConsumerStatefulWidget {
  const TaskDiscussion({
    super.key,
    required this.task,
    required this.workspace,
    this.reveal,
  });

  final Task task;
  final Workspace workspace;
  final String? reveal;

  @override
  ConsumerState<TaskDiscussion> createState() => _TaskDiscussionState();
}

class _TaskDiscussionState extends ConsumerState<TaskDiscussion> {
  final _input = TextEditingController();
  final _scrollTarget = GlobalKey();
  List<String> _mentionIds = [];
  bool _draftEdited = false;
  bool _draftStorageIssue = false;
  bool _posting = false;

  WorkspaceController get _actions => ref.read(workspaceProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_restoreDraft());
    if (widget.reveal != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _scrollTarget.currentContext;
        if (mounted && target != null) {
          unawaited(Scrollable.ensureVisible(target, alignment: 0.1));
        }
      });
    }
  }

  Future<void> _restoreDraft() async {
    final accountId = ref.read(sessionProvider).value?.id;
    if (accountId == null) return;
    try {
      final saved = await ref.read(homePreferencesProvider(accountId).future);
      if (!mounted || _draftEdited) return;
      final draft = saved.drafts[widget.task.id];
      if (draft != null) {
        _input.text = draft.text;
        setState(() => _mentionIds = draft.mentionIds);
      }
    } catch (_) {
      if (mounted) setState(() => _draftStorageIssue = true);
    }
  }

  void _saveDraft() {
    _draftEdited = true;
    final accountId = ref.read(sessionProvider).value?.id;
    if (accountId == null) return;
    final controller = ref.read(homePreferencesProvider(accountId).notifier);
    unawaited(
      _storeDraft(
        controller,
        widget.task.id,
        CommentDraft(
          text: _input.text,
          mentionIds: List.unmodifiable(_mentionIds),
          updatedAt: DateTime.now(),
        ),
      ),
    );
  }

  Future<void> _storeDraft(
    HomePreferencesController controller,
    String taskId,
    CommentDraft? draft,
  ) async {
    try {
      await controller.saveDraft(taskId, draft);
      if (mounted && _draftStorageIssue) {
        setState(() => _draftStorageIssue = false);
      }
    } catch (_) {
      if (mounted && !_draftStorageIssue) {
        setState(() => _draftStorageIssue = true);
      }
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final message = _input.text.trim();
    if (_posting || message.isEmpty) return;
    _draftEdited = true;
    final task = widget.task;
    final accountId = ref.read(sessionProvider).value?.id;
    final controller = accountId == null
        ? null
        : ref.read(homePreferencesProvider(accountId).notifier);
    final memberIds = widget.workspace
        .projectMembers(task.projectId)
        .map((member) => member.userId)
        .toSet();
    final mentions = _mentionIds.where(memberIds.contains).toList();
    setState(() => _posting = true);
    final posted = await tryAction(
      context,
      () => _actions.addComment(task.id, message, mentionIds: mentions),
    );
    if (posted && controller != null) {
      await _storeDraft(controller, task.id, null);
    }
    if (!mounted) return;
    setState(() {
      if (posted) {
        _input.clear();
        _mentionIds = [];
      }
      _posting = false;
    });
  }

  Future<void> _edit(TaskComment comment) async {
    final body = await requestText(
      context,
      title: 'Edit comment',
      label: 'Comment',
      submitLabel: 'Save',
      initial: comment.body,
      limit: 2000,
      lines: 3,
    );
    if (mounted && body != null) {
      await tryAction(context, () => _actions.editComment(comment.id, body));
    }
  }

  Future<void> _delete(TaskComment comment) async {
    if (await confirmAction(
          context,
          title: 'Delete comment?',
          message: 'This removes your comment from the discussion.',
          button: 'Delete comment',
        ) &&
        mounted) {
      await tryAction(context, () => _actions.deleteComment(comment.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final comments = widget.workspace.taskComments(widget.task.id);
    final userId = ref.watch(sessionProvider).value?.id;
    final teammates = widget.workspace
        .projectMembers(widget.task.projectId)
        .map((member) => widget.workspace.person(member.userId))
        .nonNulls
        .where((person) => person.id != userId)
        .toList();
    final choices = teammates
        .where((person) => !_mentionIds.contains(person.id))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Comments', style: theme.textTheme.titleLarge),
        const SizedBox(height: 9),
        if (comments.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'No comments yet.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        for (final comment in comments)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _Comment(
              key: widget.reveal == comment.id
                  ? _scrollTarget
                  : ValueKey(comment.id),
              comment: comment,
              person: widget.workspace.person(comment.authorId),
              mentionedPeople: comment.mentionIds
                  .map(widget.workspace.person)
                  .nonNulls
                  .toList(),
              canEdit: userId != null && userId == comment.authorId,
              onEdit: () => _edit(comment),
              onDelete: () => _delete(comment),
            ),
          ),
        TextField(
          key: widget.reveal == 'draft'
              ? _scrollTarget
              : const ValueKey('comment-input'),
          controller: _input,
          enabled: !_posting,
          maxLength: 2000,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Write a comment',
            alignLabelWithHint: true,
            counterText: '',
          ),
          onChanged: (_) => _saveDraft(),
        ),
        if (_mentionIds.isNotEmpty) ...[
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final person in teammates.where(
                (person) => _mentionIds.contains(person.id),
              ))
                InputChip(
                  label: Text('@${person.displayName}'),
                  onDeleted: _posting
                      ? null
                      : () {
                          setState(
                            () => _mentionIds = _mentionIds
                                .where((id) => id != person.id)
                                .toList(),
                          );
                          _saveDraft();
                        },
                ),
            ],
          ),
        ],
        if (_draftStorageIssue)
          Text(
            'Could not save the comment draft on this device.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 8,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (teammates.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: 'Mention teammate',
                icon: const Icon(Icons.alternate_email_rounded),
                enabled: !_posting && choices.isNotEmpty,
                itemBuilder: (context) => [
                  for (final person in choices)
                    PopupMenuItem(
                      value: person.id,
                      child: Text(person.displayName),
                    ),
                ],
                onSelected: (id) {
                  setState(() => _mentionIds = [..._mentionIds, id]);
                  _saveDraft();
                },
              ),
            ValueListenableBuilder(
              valueListenable: _input,
              builder: (context, value, _) => FilledButton.tonalIcon(
                onPressed: _posting || value.text.trim().isEmpty ? null : _post,
                icon: const Icon(Icons.send_outlined),
                label: Text(_posting ? 'Posting…' : 'Post comment'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Comment extends StatelessWidget {
  const _Comment({
    super.key,
    required this.comment,
    required this.person,
    required this.mentionedPeople,
    required this.canEdit,
    required this.onEdit,
    required this.onDelete,
  });

  final TaskComment comment;
  final Person? person;
  final List<Person> mentionedPeople;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: PersonAvatar(person),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    person?.displayName ?? 'Former teammate',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    _relativeTime(context, comment.time),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(comment.body),
                  if (mentionedPeople.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        mentionedPeople
                            .map((person) => '@${person.displayName}')
                            .join('  '),
                        style: TextStyle(color: theme.colorScheme.primary),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (canEdit)
            PopupMenuButton<bool>(
              tooltip: 'Comment options',
              onSelected: (edit) {
                if (edit) {
                  onEdit();
                } else {
                  onDelete();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: true, child: Text('Edit comment')),
                PopupMenuItem(value: false, child: Text('Delete comment')),
              ],
            ),
        ],
      ),
    );
  }
}

String _relativeTime(BuildContext context, DateTime time) {
  final ago = DateTime.now().difference(time);
  if (ago.inMinutes < 1) return 'Just now';
  if (ago.inHours < 1) return '${ago.inMinutes} min ago';
  if (ago.inDays < 1) return '${ago.inHours} h ago';
  if (ago.inDays < 7) {
    return '${ago.inDays} ${ago.inDays == 1 ? 'day' : 'days'} ago';
  }
  return MaterialLocalizations.of(context).formatMediumDate(time.toLocal());
}
