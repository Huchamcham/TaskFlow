import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/demo_workspace_repository.dart';
import 'package:taskflow/core/workspace/workspace.dart';
import 'package:taskflow/core/workspace/workspace_provider.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/assistant/assistant.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/home/home_screen.dart';

import 'support/memory_preferences.dart';

/// The demo workspace, with an assistant that gives a fixed answer.
class _ScriptedAssistant implements WorkspaceRepository {
  _ScriptedAssistant(this._inner, this.answer);

  final WorkspaceRepository _inner;
  final Json answer;
  final requests = <Json>[];

  /// When set, the reply is "written" in these steps, waiting for [gate] before finishing.
  List<String> steps = const [];
  Future<void>? gate;

  @override
  Future<Json> askAssistant(Json request, {void Function(String replySoFar)? onText}) async {
    requests.add(request);
    for (final step in steps) {
      onText?.call(step);
    }
    await gate;
    return answer;
  }

  @override
  Future<Workspace> fetch() => _inner.fetch();

  @override
  Future<String> storeAvatar(Uint8List bytes, String mimeType) => _inner.storeAvatar(bytes, mimeType);

  @override
  Future<void> removeAvatar(String url) => _inner.removeAvatar(url);
  @override
  Future<String?> mutate(Operation operation, Json parameters) => _inner.mutate(operation, parameters);
  @override
  Stream<void> changes(String userId) => _inner.changes(userId);
  @override
  Future<List<ActivityEntry>> activity(String taskId) => _inner.activity(taskId);
  @override
  Future<String> storeFile(String path, Uint8List bytes, String mimeType) => _inner.storeFile(path, bytes, mimeType);
  @override
  Future<Uri> fileLink(String path) => _inner.fileLink(path);
  @override
  Future<void> removeStoredFile(String path) => _inner.removeStoredFile(path);
}

Future<ProviderContainer> _container(Json answer) async {
  final preferences = MemoryPreferences();
  final scripted = _ScriptedAssistant(DemoWorkspaceRepository(preferences), answer);
  final container = ProviderContainer(overrides: [
    preferencesProvider.overrideWithValue(preferences),
    workspaceRepositoryProvider.overrideWithValue(scripted),
  ]);
  addTearDown(container.dispose);
  container.listen(workspaceProvider, (_, _) {});
  container.listen(assistantProvider, (_, _) {});
  await container.read(sessionProvider.future);
  await container.read(workspaceProvider.future);
  return container;
}

void main() {
  test('suggested tasks are created only when applied, with their details', () async {
    final container = await _container({
      'reply': 'Book the venue before Friday.',
      'remaining': 29,
      'proposals': [
        {
          'type': 'create_task', 'project_id': 'launch', 'section_id': 'launch-0', 'title': 'Book the venue',
          'description': 'Two quotes first', 'assignee_id': 'demo-sam', 'due_date': '2026-12-12',
          'priority': 'high', 'recurrence': null,
        },
        {'type': 'mystery'},
      ],
    });
    final assistant = container.read(assistantProvider.notifier);
    await assistant.send('What should we do about the venue?');

    var state = container.read(assistantProvider);
    expect(state.messages.map((m) => m.fromUser), [true, false]);
    expect(state.messages.last.text, 'Book the venue before Friday.');
    expect(state.messages.last.proposals, hasLength(1), reason: 'unknown suggestions are ignored');
    expect(state.remaining, 29);
    expect(container.read(workspaceProvider).value!.tasks.any((t) => t.title == 'Book the venue'), isFalse);

    await assistant.apply(1, 0);
    final task = container.read(workspaceProvider).value!.tasks.firstWhere((t) => t.title == 'Book the venue');
    expect(task.assigneeId, 'demo-sam');
    expect(task.dueDate, DateTime(2026, 12, 12));
    expect(task.priority, Priority.high);
    expect(task.description, 'Two quotes first');
    expect(container.read(assistantProvider).messages.last.applied, {0});
  });

  test('the reply shows while it is being written, then becomes a message', () async {
    final preferences = MemoryPreferences();
    final scripted = _ScriptedAssistant(DemoWorkspaceRepository(preferences), {'reply': 'Two tasks are overdue.', 'proposals': []});
    final finish = Completer<void>();
    scripted
      ..steps = ['Two', 'Two tasks', 'Two tasks are']
      ..gate = finish.future;
    final container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(preferences),
      workspaceRepositoryProvider.overrideWithValue(scripted),
    ]);
    addTearDown(container.dispose);
    container.listen(assistantProvider, (_, _) {});
    await container.read(sessionProvider.future);
    final assistant = container.read(assistantProvider.notifier);

    final sending = assistant.send('What is overdue?');
    await Future<void>.delayed(Duration.zero);
    var state = container.read(assistantProvider);
    expect(state.sending, isTrue);
    expect(state.partial, 'Two tasks are');
    expect(state.messages, hasLength(1), reason: 'the reply is not a message until it is finished');

    finish.complete();
    await sending;
    state = container.read(assistantProvider);
    expect(state.partial, isEmpty);
    expect(state.messages.last.text, 'Two tasks are overdue.');
  });

  test('the conversation is sent with each question', () async {
    final preferences = MemoryPreferences();
    final scripted = _ScriptedAssistant(DemoWorkspaceRepository(preferences), {'reply': 'Sure.', 'proposals': []});
    final container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(preferences),
      workspaceRepositoryProvider.overrideWithValue(scripted),
    ]);
    addTearDown(container.dispose);
    container.listen(assistantProvider, (_, _) {});
    await container.read(sessionProvider.future);
    final assistant = container.read(assistantProvider.notifier);
    await assistant.send('First');
    await assistant.send('Second');
    final last = scripted.requests.last;
    expect(last['mode'], 'chat');
    expect((last['messages'] as List).map((m) => m['content']), ['First', 'Sure.', 'Second']);
    expect(last['today'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });

  test('suggested subtasks can be added to a task', () async {
    final container = await _container({
      'reply': 'Here is a plan.',
      'proposals': [
        {'type': 'add_subtasks', 'task_id': 'schedule', 'titles': ['Pick the times', 'Write the posts']},
      ],
    });
    final assistant = container.read(assistantProvider.notifier);
    final task = container.read(workspaceProvider).value!.task('schedule')!;
    final titles = await assistant.suggestSubtasks(task);
    expect(titles, ['Pick the times', 'Write the posts']);
    await assistant.addSubtasks('schedule', titles.take(1).toList());
    final subtasks = container.read(workspaceProvider).value!.subtasks('schedule');
    expect(subtasks.map((t) => t.title), contains('Pick the times'));
    expect(subtasks.map((t) => t.title), isNot(contains('Write the posts')));
  });

  testWidgets('in demo mode the assistant explains it needs the server', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(MemoryPreferences()),
        initialThemeProvider.overrideWithValue(ThemeMode.light),
      ],
      child: const TaskFlowApp(),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Ask the assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Ask about your work'), findsOneWidget);
    await tester.tap(find.text('What should I work on today?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('connected to Supabase'), findsOneWidget);
  });
}
