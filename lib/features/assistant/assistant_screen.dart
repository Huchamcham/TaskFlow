import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import 'assistant.dart';

const _starters = [
  'What should I work on today?',
  "What's overdue across my projects?",
  'Summarise what my team finished this week',
  'Which tasks are waiting for my review?',
];

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key, this.summarizeProjectId});

  /// When set, the screen opens by summarising this project.
  final String? summarizeProjectId;

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _busyProposals = <(int, int)>{};

  AssistantController get _assistant => ref.read(assistantProvider.notifier);

  @override
  void initState() {
    super.initState();
    final projectId = widget.summarizeProjectId;
    if (projectId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final project = (await ref.read(workspaceProvider.future)).project(projectId);
        if (project != null && mounted) await _run(() => _assistant.summarizeProject(project));
      });
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    final future = action();
    _scrollToEnd();
    await future;
    _scrollToEnd();
  }

  void _scrollToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      _scroll.animateTo(_scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  });

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _text.text).trim();
    if (text.isEmpty) return;
    _text.clear();
    await _run(() => _assistant.send(text));
  }

  Future<void> _apply(int message, int proposal) async {
    setState(() => _busyProposals.add((message, proposal)));
    final applied = await tryAction(context, () => _assistant.apply(message, proposal));
    if (mounted) {
      setState(() => _busyProposals.remove((message, proposal)));
      if (applied) showNotice(context, 'Done.');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the reply in view as it is written, unless the person scrolled up to read.
    ref.listen(assistantProvider.select((state) => state.partial), (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        final position = _scroll.position;
        if (position.maxScrollExtent - position.pixels < 160) _scroll.jumpTo(position.maxScrollExtent);
      });
    });
    final state = ref.watch(assistantProvider);
    final workspace = ref.watch(workspaceProvider).asData?.value;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Assistant'),
        actions: [
          if (state.remaining != null)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(child: Text('${state.remaining} left today',
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
            ),
        ],
      ),
      body: SafeArea(child: Column(children: [
        Expanded(child: state.messages.isEmpty
          ? ListView(padding: const EdgeInsets.all(20), children: [
              EmptyPanel(
                icon: Icons.auto_awesome_rounded,
                title: 'Ask about your work',
                message: 'The assistant reads the projects you can see. It suggests changes, '
                    'and nothing changes until you tap to apply.',
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                for (final starter in _starters)
                  ActionChip(label: Text(starter), onPressed: state.sending ? null : () => _send(starter)),
              ]),
            ])
          : ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              itemCount: state.messages.length + (state.sending ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == state.messages.length) {
                  // The reply as it is being written, or "Thinking…" until the first words arrive.
                  return state.partial.isEmpty
                      ? const _Thinking()
                      : _Bubble(
                          message: AssistantMessage(fromUser: false, text: state.partial),
                          workspace: workspace,
                          busy: (_) => false,
                          onApply: (_) {},
                          onDismiss: (_) {},
                        );
                }
                final message = state.messages[index];
                return _Bubble(
                  message: message,
                  workspace: workspace,
                  busy: (proposal) => _busyProposals.contains((index, proposal)),
                  onApply: (proposal) => _apply(index, proposal),
                  onDismiss: (proposal) => _assistant.dismiss(index, proposal),
                );
              },
            )),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Row(children: [
            Expanded(child: TextField(
              controller: _text,
              enabled: !state.sending,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              decoration: const InputDecoration(hintText: 'Ask or tell the assistant…', counterText: '', isDense: true),
              onSubmitted: (_) => _send(),
            )),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Send',
              onPressed: state.sending ? null : _send,
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
          ]),
        ),
      ])),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(children: [
      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      const SizedBox(width: 10),
      Text('Thinking…', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message, required this.workspace, required this.busy,
    required this.onApply, required this.onDismiss,
  });

  final AssistantMessage message;
  final Workspace? workspace;
  final bool Function(int) busy;
  final void Function(int) onApply;
  final void Function(int) onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final user = message.fromUser;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: user ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: user
                    ? colors.primaryContainer
                    : message.failed ? colors.errorContainer : colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: SelectableText(message.text, style: TextStyle(
                color: user
                    ? colors.onPrimaryContainer
                    : message.failed ? colors.onErrorContainer : colors.onSurface,
              )),
            ),
            for (var i = 0; i < message.proposals.length; i++)
              if (!message.applied.contains(-i - 1))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _ProposalCard(
                    proposal: message.proposals[i],
                    workspace: workspace,
                    applied: message.applied.contains(i),
                    busy: busy(i),
                    onApply: () => onApply(i),
                    onDismiss: () => onDismiss(i),
                  ),
                ),
          ]),
        ),
      ),
    );
  }
}

class _ProposalCard extends StatelessWidget {
  const _ProposalCard({
    required this.proposal, required this.workspace, required this.applied, required this.busy,
    required this.onApply, required this.onDismiss,
  });

  final AssistantProposal proposal;
  final Workspace? workspace;
  final bool applied;
  final bool busy;
  final VoidCallback onApply;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final (icon, heading, lines) = switch (proposal) {
      NewTaskProposal(:final title, :final projectId, :final assigneeId, :final dueDate, :final priority, :final recurrence) => (
        Icons.add_task_rounded,
        'New task: $title',
        [
          workspace?.project(projectId)?.name ?? 'Project',
          if (assigneeId != null) 'For ${workspace?.person(assigneeId)?.displayName ?? 'a teammate'}',
          if (dueDate != null) 'Due ${localizations.formatMediumDate(dueDate)}',
          if (priority != Priority.medium) '${priority.label} priority',
          if (recurrence != null) recurrence.label,
        ],
      ),
      SubtasksProposal(:final taskId, :final titles) => (
        Icons.checklist_rounded,
        'Subtasks for ${workspace?.task(taskId)?.title ?? 'a task'}',
        [for (final title in titles) '• $title'],
      ),
    };
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(heading, style: theme.textTheme.titleSmall)),
        ]),
        const SizedBox(height: 4),
        for (final line in lines)
          Padding(padding: const EdgeInsets.only(left: 28, top: 2), child: Text(line,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
        Align(alignment: Alignment.centerRight, child: applied
          ? Padding(
              padding: const EdgeInsets.all(10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.check_circle_rounded, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                const Text('Applied'),
              ]),
            )
          : Wrap(spacing: 4, children: [
              TextButton(onPressed: busy ? null : onDismiss, child: const Text('Dismiss')),
              FilledButton.tonal(onPressed: busy ? null : onApply, child: Text(busy ? 'Applying…' : 'Apply')),
            ])),
      ]),
    );
  }
}

/// Asks the assistant for subtasks and lets the person pick which to add.
Future<void> showSubtaskSuggestions(BuildContext context, Task task) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _SubtaskSuggestions(task: task),
);

class _SubtaskSuggestions extends ConsumerStatefulWidget {
  const _SubtaskSuggestions({required this.task});
  final Task task;

  @override
  ConsumerState<_SubtaskSuggestions> createState() => _SubtaskSuggestionsState();
}

class _SubtaskSuggestionsState extends ConsumerState<_SubtaskSuggestions> {
  late final Future<List<String>> _suggestions =
      ref.read(assistantProvider.notifier).suggestSubtasks(widget.task);
  final _unchecked = <String>{};
  bool _adding = false;

  Future<void> _add(List<String> titles) async {
    final chosen = titles.where((title) => !_unchecked.contains(title)).toList();
    if (chosen.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => _adding = true);
    final navigator = Navigator.of(context);
    final added = await tryAction(context, () => ref.read(assistantProvider.notifier).addSubtasks(widget.task.id, chosen));
    if (added) {
      navigator.pop();
    } else if (mounted) {
      setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: FutureBuilder<List<String>>(
        future: _suggestions,
        builder: (context, snapshot) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.auto_awesome_rounded, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text('Suggested subtasks', style: theme.textTheme.titleLarge)),
          ]),
          const SizedBox(height: 12),
          if (snapshot.connectionState != ConnectionState.done)
            const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator()))
          else if (snapshot.hasError)
            Text(friendlyError(snapshot.error!), style: TextStyle(color: theme.colorScheme.error))
          else if (snapshot.data!.isEmpty)
            const Text('The assistant had no new steps to suggest for this task.')
          else ...[
            Text('Untick any you don\'t want, then add the rest.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
            Flexible(child: ListView(shrinkWrap: true, children: [
              for (final title in snapshot.data!)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: !_unchecked.contains(title),
                  title: Text(title),
                  onChanged: _adding ? null : (value) => setState(() {
                    if (value == true) { _unchecked.remove(title); } else { _unchecked.add(title); }
                  }),
                ),
            ])),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _adding ? null : () => _add(snapshot.data!),
              child: Text(_adding ? 'Adding…' : 'Add subtasks'),
            ),
          ],
        ]),
      ),
    ));
  }
}
