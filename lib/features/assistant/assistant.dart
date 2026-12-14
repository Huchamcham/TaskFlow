import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../../core/workspace/workspace_repository.dart';
import '../auth/auth_repository.dart';

/// A change the assistant suggests. Nothing happens until the person applies it.
sealed class AssistantProposal {
  const AssistantProposal();

  static AssistantProposal? fromJson(Json json) => switch (json['type']) {
    'create_task' => NewTaskProposal(
      projectId: json['project_id'] as String,
      sectionId: json['section_id'] as String?,
      title: json['title'] as String,
      description: json['description'] as String? ?? '',
      assigneeId: json['assignee_id'] as String?,
      dueDate: parseDate(json['due_date'] as String?),
      priority: Priority.values.where((p) => p.name == json['priority']).firstOrNull ?? Priority.medium,
      recurrence: Recurrence.fromKey(json['recurrence'] as String?),
    ),
    'add_subtasks' => SubtasksProposal(
      taskId: json['task_id'] as String,
      titles: (json['titles'] as List<dynamic>).cast<String>(),
    ),
    _ => null,
  };
}

class NewTaskProposal extends AssistantProposal {
  const NewTaskProposal({
    required this.projectId, required this.title, this.sectionId, this.description = '',
    this.assigneeId, this.dueDate, this.priority = Priority.medium, this.recurrence,
  });

  final String projectId;
  final String? sectionId;
  final String title;
  final String description;
  final String? assigneeId;
  final DateTime? dueDate;
  final Priority priority;
  final Recurrence? recurrence;
}

class SubtasksProposal extends AssistantProposal {
  const SubtasksProposal({required this.taskId, required this.titles});

  final String taskId;
  final List<String> titles;
}

/// One bubble in the conversation.
class AssistantMessage {
  const AssistantMessage({
    required this.fromUser, required this.text, this.proposals = const [], this.applied = const {},
    this.failed = false,
  });

  final bool fromUser;
  final String text;
  final List<AssistantProposal> proposals;

  /// Indexes of proposals already applied (or dismissed, stored as negative indexes - 1).
  final Set<int> applied;
  final bool failed;

  AssistantMessage withApplied(int index) =>
      AssistantMessage(fromUser: fromUser, text: text, proposals: proposals, applied: {...applied, index}, failed: failed);
}

class AssistantState {
  const AssistantState({this.messages = const [], this.sending = false, this.remaining, this.partial = ''});

  final List<AssistantMessage> messages;
  final bool sending;

  /// The reply so far while it is being written.
  final String partial;

  /// Messages left today, once the server has said.
  final int? remaining;

  AssistantState copyWith({List<AssistantMessage>? messages, bool? sending, int? remaining, String? partial}) =>
      AssistantState(
        messages: messages ?? this.messages,
        sending: sending ?? this.sending,
        remaining: remaining ?? this.remaining,
        partial: partial ?? this.partial,
      );
}

/// The conversation lasts for the session and is cleared when the account changes.
final assistantProvider = NotifierProvider<AssistantController, AssistantState>(AssistantController.new);

class AssistantController extends Notifier<AssistantState> {
  @override
  AssistantState build() {
    ref.watch(sessionProvider.select((session) => session.value?.id));
    return const AssistantState();
  }

  String get _today => dateKey(calendarDay(DateTime.now()));

  Future<void> send(String text) {
    final question = text.trim();
    if (question.isEmpty) return Future.value();
    final history = [
      for (final message in state.messages)
        if (!message.failed) {'role': message.fromUser ? 'user' : 'assistant', 'content': message.text},
      {'role': 'user', 'content': question},
    ];
    return _ask(question, {'mode': 'chat', 'messages': history});
  }

  Future<void> summarizeProject(Project project) =>
      _ask('Summarise ${project.name}', {'mode': 'summarize_project', 'projectId': project.id, 'messages': []});

  /// Asks for subtasks for one task and returns the suggested titles, without touching the chat.
  Future<List<String>> suggestSubtasks(Task task) async {
    final answer = await ref.read(workspaceRepositoryProvider).askAssistant({
      'mode': 'breakdown_task', 'taskId': task.id, 'messages': <Json>[], 'today': _today,
    });
    _remember(answer);
    return [
      for (final proposal in _proposals(answer))
        if (proposal case SubtasksProposal(:final taskId, :final titles) when taskId == task.id) ...titles,
    ];
  }

  Future<void> _ask(String shown, Json request) async {
    if (state.sending) return;
    state = state.copyWith(
      sending: true,
      partial: '',
      messages: [...state.messages, AssistantMessage(fromUser: true, text: shown)],
    );
    try {
      final answer = await ref.read(workspaceRepositoryProvider).askAssistant(
        {...request, 'today': _today},
        // Shows the reply as it is written.
        onText: (replySoFar) {
          if (state.sending) state = state.copyWith(partial: replySoFar);
        },
      );
      _remember(answer);
      state = state.copyWith(sending: false, partial: '', messages: [
        ...state.messages,
        AssistantMessage(fromUser: false, text: answer['reply'] as String? ?? '', proposals: _proposals(answer)),
      ]);
    } catch (error) {
      state = state.copyWith(sending: false, partial: '', messages: [
        ...state.messages,
        AssistantMessage(
          fromUser: false,
          failed: true,
          text: error is WorkspaceException ? error.message : 'Could not reach the assistant. Check your connection.',
        ),
      ]);
    }
  }

  void _remember(Json answer) {
    final remaining = (answer['remaining'] as num?)?.toInt();
    if (remaining != null) state = state.copyWith(remaining: remaining);
  }

  List<AssistantProposal> _proposals(Json answer) => [
    for (final item in (answer['proposals'] as List<dynamic>? ?? const []))
      if (item is Map) ?AssistantProposal.fromJson(item.cast<String, dynamic>()),
  ];

  /// Applies one suggestion using the same checked actions as the rest of the app.
  Future<void> apply(int messageIndex, int proposalIndex) async {
    final message = state.messages[messageIndex];
    await applyProposal(message.proposals[proposalIndex]);
    _mark(messageIndex, proposalIndex);
  }

  void dismiss(int messageIndex, int proposalIndex) => _mark(messageIndex, -proposalIndex - 1);

  void _mark(int messageIndex, int value) {
    final messages = [...state.messages];
    messages[messageIndex] = messages[messageIndex].withApplied(value);
    state = state.copyWith(messages: messages);
  }

  Future<void> applyProposal(AssistantProposal proposal) async {
    final actions = ref.read(workspaceProvider.notifier);
    switch (proposal) {
      case NewTaskProposal():
        final id = await actions.addTask(
          projectId: proposal.projectId, title: proposal.title, sectionId: proposal.sectionId,
        );
        final patch = <String, dynamic>{
          if (proposal.description.isNotEmpty) 'description': proposal.description,
          if (proposal.assigneeId != null) 'assignee_id': proposal.assigneeId,
          if (proposal.dueDate != null) 'due_date': dateKey(proposal.dueDate!),
          if (proposal.priority != Priority.medium) 'priority': proposal.priority.name,
          if (proposal.recurrence != null) 'recurrence': proposal.recurrence!.name,
        };
        if (patch.isNotEmpty) await actions.updateTask(id, patch);
      case SubtasksProposal():
        await addSubtasks(proposal.taskId, proposal.titles);
    }
  }

  Future<void> addSubtasks(String taskId, List<String> titles) async {
    final workspace = await ref.read(workspaceProvider.future);
    final task = workspace.task(taskId);
    if (task == null) throw const WorkspaceException('That task is no longer available.');
    final actions = ref.read(workspaceProvider.notifier);
    for (final title in titles) {
      await actions.addTask(projectId: task.projectId, title: title, parentId: task.id);
    }
  }
}
