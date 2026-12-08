import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device_preferences.dart';
import '../../core/workspace/workspace.dart';
import '../auth/auth_repository.dart';

enum HomePanel {
  attention('Needs your attention'),
  delegated('Assigned by me'),
  drafts('Draft comments'),
  recents('Recent tasks'),
  projects('Projects'),
  progress('Weekly project progress'),
  assigned('My tasks'),
  mentions('Comments mentioning me');

  const HomePanel(this.title);
  final String title;
}

class HomeLayout {
  const HomeLayout({this.order = HomePanel.values, this.hidden = const {}});

  factory HomeLayout.fromJson(Json data) {
    final panels = {for (final panel in HomePanel.values) panel.name: panel};
    final order = _strings(
      data['order'],
    ).map((name) => panels[name]).nonNulls.toSet();
    return HomeLayout(
      order: List.unmodifiable({...order, ...HomePanel.values}),
      hidden: Set.unmodifiable(
        _strings(data['hidden']).map((name) => panels[name]).nonNulls,
      ),
    );
  }

  final List<HomePanel> order;
  final Set<HomePanel> hidden;

  Iterable<HomePanel> get visible =>
      order.where((panel) => !hidden.contains(panel));

  Json toJson() => {
    'order': order.map((panel) => panel.name).toList(),
    'hidden': hidden.map((panel) => panel.name).toList(),
  };
}

class CommentDraft {
  const CommentDraft({
    required this.text,
    required this.mentionIds,
    required this.updatedAt,
  });

  factory CommentDraft.fromJson(Json data) => CommentDraft(
    text: data['text'] is String ? data['text'] as String : '',
    mentionIds: _strings(data['mentions']),
    updatedAt:
        DateTime.tryParse('${data['updatedAt']}') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );

  final String text;
  final List<String> mentionIds;
  final DateTime updatedAt;

  bool get isEmpty => text.trim().isEmpty && mentionIds.isEmpty;

  Json toJson() => {
    'text': text,
    'mentions': mentionIds,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

class HomePreferences {
  const HomePreferences({
    this.layout = const HomeLayout(),
    this.recentTasks = const [],
    this.recentProjects = const [],
    this.drafts = const {},
    this.progressProjectId,
  });

  factory HomePreferences.fromJson(Json data) {
    final savedLayout = data['layout'];
    final savedDrafts = data['drafts'];
    final progressProjectId = data['progressProjectId'];
    return HomePreferences(
      layout: savedLayout is Json
          ? HomeLayout.fromJson(savedLayout)
          : const HomeLayout(),
      recentTasks: _strings(data['recentTasks']),
      recentProjects: _strings(data['recentProjects']),
      drafts: Map.unmodifiable({
        if (savedDrafts is Json)
          for (final entry in savedDrafts.entries)
            if (entry.value is Json)
              entry.key: CommentDraft.fromJson(entry.value as Json),
      }),
      progressProjectId: progressProjectId is String ? progressProjectId : null,
    );
  }

  final HomeLayout layout;
  final List<String> recentTasks;
  final List<String> recentProjects;
  final Map<String, CommentDraft> drafts;
  final String? progressProjectId;

  HomePreferences copyWith({
    HomeLayout? layout,
    List<String>? recentTasks,
    List<String>? recentProjects,
    Map<String, CommentDraft>? drafts,
    String? progressProjectId,
  }) => HomePreferences(
    layout: layout ?? this.layout,
    recentTasks: recentTasks ?? this.recentTasks,
    recentProjects: recentProjects ?? this.recentProjects,
    drafts: drafts ?? this.drafts,
    progressProjectId: progressProjectId ?? this.progressProjectId,
  );

  Json toJson() => {
    'layout': layout.toJson(),
    'recentTasks': recentTasks,
    'recentProjects': recentProjects,
    'drafts': drafts.map((id, draft) => MapEntry(id, draft.toJson())),
    'progressProjectId': progressProjectId,
  };
}

List<String> _strings(Object? source) =>
    source is List ? List.unmodifiable(source.whereType<String>()) : const [];

final homePreferencesProvider =
    AsyncNotifierProvider.family<
      HomePreferencesController,
      HomePreferences,
      String
    >(HomePreferencesController.new);

class HomePreferencesController extends AsyncNotifier<HomePreferences> {
  HomePreferencesController(this.accountId);

  final String accountId;
  Future<void> _writes = Future.value();

  String get _storageKey => 'taskflow.home.$accountId.v1';

  @override
  Future<HomePreferences> build() async {
    final saved = await ref.watch(preferencesProvider).read(_storageKey);
    if (saved == null) return const HomePreferences();
    try {
      final data = jsonDecode(saved);
      return data is Json
          ? HomePreferences.fromJson(data)
          : const HomePreferences();
    } on FormatException {
      return const HomePreferences();
    }
  }

  Future<void> saveLayout(HomeLayout layout) =>
      _update((data) => data.copyWith(layout: layout));

  Future<void> selectProgressProject(String id) =>
      _update((data) => data.copyWith(progressProjectId: id));

  Future<void> visit(String projectId, {String? taskId}) => _update((data) {
    if (data.recentProjects.firstOrNull == projectId &&
        (taskId == null || data.recentTasks.firstOrNull == taskId)) {
      return data;
    }
    return data.copyWith(
      recentProjects: _promote(data.recentProjects, projectId),
      recentTasks: taskId == null
          ? data.recentTasks
          : _promote(data.recentTasks, taskId),
    );
  });

  Future<void> saveDraft(String taskId, CommentDraft? draft) => _update((data) {
    final drafts = {...data.drafts};
    if (draft == null || draft.isEmpty) {
      if (drafts.remove(taskId) == null) return data;
    } else {
      drafts[taskId] = draft;
    }
    return data.copyWith(drafts: Map.unmodifiable(drafts));
  });

  Future<void> _update(HomePreferences Function(HomePreferences) change) async {
    final preferences = ref.read(preferencesProvider);
    final loaded = await future;
    if (!ref.mounted) return;
    final previous = state.value ?? loaded;
    final next = change(previous);
    if (identical(next, previous)) return;
    state = AsyncData(next);

    final encoded = jsonEncode(next.toJson());
    final write = _writes.then((_) => preferences.write(_storageKey, encoded));
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try {
      await write;
    } catch (_) {
      if (ref.mounted && identical(state.value, next)) {
        state = AsyncData(previous);
      }
      rethrow;
    }
  }

  List<String> _promote(List<String> ids, String id) =>
      List.unmodifiable([id, ...ids.where((item) => item != id)].take(12));
}

void recordHomeVisit(WidgetRef ref, String projectId, {String? taskId}) {
  final accountId = ref.read(sessionProvider).value?.id;
  if (accountId == null) return;
  final controller = ref.read(homePreferencesProvider(accountId).notifier);
  unawaited(controller.visit(projectId, taskId: taskId).onError((_, _) {}));
}
