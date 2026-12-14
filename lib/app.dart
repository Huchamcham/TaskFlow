import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/theme.dart';
import 'core/ui.dart';
import 'core/workspace/workspace_provider.dart';
import 'features/auth/accounts.dart';
import 'features/auth/auth_repository.dart';
import 'features/assistant/assistant_screen.dart';
import 'features/auth/auth_screen.dart';
import 'features/calendar/calendar_screen.dart';
import 'features/companies/companies_screen.dart';
import 'features/companies/company_screen.dart';
import 'features/home/home_screen.dart';
import 'features/insights/insights_screen.dart';
import 'features/members/members_screen.dart';
import 'features/profile/choose_name_screen.dart';
import 'features/push/push.dart';
import 'features/reminders/reminders.dart';
import 'features/profile/profile_screen.dart';
import 'features/search/search_screen.dart';
import 'features/projects/project_form.dart';
import 'features/projects/project_screen.dart';
import 'features/projects/projects_screen.dart';
import 'features/tasks/my_tasks_screen.dart';
import 'features/tasks/task_detail_screen.dart';

final _routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouterRefresh();
  // Detail screens open on the root navigator, full screen above the tab bar.
  final root = GlobalKey<NavigatorState>(debugLabel: 'root');
  ref.listen(sessionProvider, (_, _) => refresh.update());
  ref.listen(needsNameProvider, (_, _) => refresh.update());
  final router = GoRouter(
    navigatorKey: root,
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final path = state.uri.path;
      final authPage = path == '/login' || path == '/signup';
      // Signed-in people can open the sign-in pages to add another account.
      final adding = authPage && state.uri.queryParameters['add'] == '1';
      if (session.isLoading && !session.hasValue) return path == '/' ? null : '/';
      if (session.value == null) return authPage ? null : '/login';
      if (adding) {
        // Back to Profile as soon as the new account is signed in.
        final from = ref.read(addingFromProvider);
        return from != null && from != session.value!.id ? '/profile' : null;
      }
      // New Google accounts choose their name before anything else.
      final needsName = ref.read(needsNameProvider);
      if (needsName) return path == '/welcome' ? null : '/welcome';
      return authPage || path == '/' || path == '/welcome' ? '/home' : null;
    },
    errorBuilder: (context, state) => Scaffold(body: Center(child: EmptyPanel(
      icon: Icons.link_off_rounded,
      title: 'This screen is unavailable',
      action: FilledButton.tonal(
        onPressed: () => context.go('/projects'),
        child: const Text('Go to projects'),
      ),
    ))),
    routes: [
      GoRoute(path: '/', builder: (context, state) => const Scaffold(body: LoadingRows())),
      GoRoute(path: '/login', builder: (context, state) => AuthScreen(
        adding: state.uri.queryParameters['add'] == '1',
      )),
      GoRoute(path: '/welcome', builder: (context, state) => const ChooseNameScreen()),
      GoRoute(path: '/signup', builder: (context, state) => AuthScreen(
        signUp: true, adding: state.uri.queryParameters['add'] == '1',
      )),
      // The four tabs share one tab bar that stays in place, and each tab keeps its own state.
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _TabShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/projects',
              builder: (context, state) => const ProjectsScreen(),
              routes: [
                GoRoute(
                  path: 'new',
                  parentNavigatorKey: root,
                  builder: (context, state) => ProjectForm(companyId: state.uri.queryParameters['company']),
                ),
                GoRoute(
                  path: ':projectId',
                  parentNavigatorKey: root,
                  builder: (context, state) => ProjectScreen(
                    key: ValueKey(state.pathParameters['projectId']),
                    projectId: state.pathParameters['projectId']!,
                  ),
                  routes: [
                    GoRoute(path: 'edit', parentNavigatorKey: root, builder: (context, state) => ProjectForm(
                      projectId: state.pathParameters['projectId'],
                    )),
                    GoRoute(path: 'members', parentNavigatorKey: root, builder: (context, state) => MembersScreen(
                      projectId: state.pathParameters['projectId']!,
                    )),
                    GoRoute(path: 'tasks/:taskId', parentNavigatorKey: root, builder: (context, state) => TaskDetailScreen(
                      projectId: state.pathParameters['projectId']!,
                      taskId: state.pathParameters['taskId']!,
                      revealComment: state.uri.queryParameters['comment'],
                    )),
                  ],
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/my-tasks', builder: (context, state) => const MyTasksScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/profile', builder: (context, state) => const ProfileScreen()),
          ]),
        ],
      ),
      GoRoute(
        path: '/companies', builder: (context, state) => const CompaniesScreen(),
        routes: [
          GoRoute(path: ':companyId', builder: (context, state) => CompanyScreen(
            key: ValueKey(state.pathParameters['companyId']),
            companyId: state.pathParameters['companyId']!,
          )),
        ],
      ),
      GoRoute(path: '/assistant', builder: (context, state) => AssistantScreen(
        summarizeProjectId: state.uri.queryParameters['summarize'],
      )),
      GoRoute(path: '/calendar', builder: (context, state) => const CalendarScreen()),
      GoRoute(path: '/insights', builder: (context, state) => InsightsScreen(
        projectId: state.uri.queryParameters['project'],
      )),
      GoRoute(path: '/search', builder: (context, state) => const SearchScreen()),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});

class _TabShell extends ConsumerWidget {
  const _TabShell({required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Column(children: [
      const _OfflineBanner(),
      Expanded(child: MediaQuery.removePadding(
        context: context,
        removeTop: ref.watch(syncStatusProvider.select((status) => status.offline)),
        child: shell,
      )),
    ]),
    bottomNavigationBar: WorkspaceTabs(
      selected: WorkspaceTab.values[shell.currentIndex],
      // Tapping the current tab again returns it to its first screen.
      onSelect: (tab) => shell.goBranch(tab.index, initialLocation: tab.index == shell.currentIndex),
    ),
  );
}

/// Shown while the app is working from the copy saved on this phone.
class _OfflineBanner extends ConsumerWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider);
    if (!status.offline) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final waiting = status.pending == 0
        ? 'Changes you make will sync when you reconnect.'
        : '${status.pending} ${status.pending == 1 ? 'change' : 'changes'} waiting to sync.';
    return Material(
      color: colors.secondaryContainer,
      child: SafeArea(bottom: false, child: Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Icon(Icons.cloud_off_rounded, color: colors.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(child: Text("You're offline. $waiting",
              style: TextStyle(color: colors.onSecondaryContainer))),
            TextButton(
              onPressed: () => ref.read(syncStatusProvider.notifier).retry(),
              child: const Text('Retry'),
            ),
          ]),
        ),
      )),
    );
  }
}

class _RouterRefresh extends ChangeNotifier {
  void update() => notifyListeners();
}

class TaskFlowApp extends ConsumerStatefulWidget {
  const TaskFlowApp({super.key});

  @override
  ConsumerState<TaskFlowApp> createState() => _TaskFlowAppState();
}

class _TaskFlowAppState extends ConsumerState<TaskFlowApp> with WidgetsBindingObserver {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<String>? _reminderTaps;
  final _pushSubscriptions = <StreamSubscription<PushMessage>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final reminders = ref.read(reminderPlatformProvider);
    _reminderTaps = reminders.taps.listen(_openReminder);
    unawaited(reminders.launchPayload().then((payload) {
      if (payload != null) _openReminder(payload);
    }, onError: (Object _) {}));
    final push = ref.read(pushPlatformProvider);
    _pushSubscriptions
      ..add(push.opened.listen((message) => _open(message.location)))
      ..add(push.foreground.listen(_showPush));
    unawaited(push.initial().then((message) => _open(message?.location), onError: (Object _) {}));
  }

  /// Notifications that arrive while the app is open show inside it.
  void _showPush(PushMessage message) {
    final title = message.title;
    if (title == null) return;
    final location = message.location;
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message.body == null ? title : '$title\n${message.body}'),
        action: location == null ? null : SnackBarAction(label: 'Open', onPressed: () => _open(location)),
      ));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_reminderTaps?.cancel());
    for (final subscription in _pushSubscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  /// Opens the task a tapped reminder is about, once someone is signed in.
  Future<void> _openReminder(String payload) => _open(reminderLocation(payload));

  /// Opens a task from a notification, once someone is signed in.
  Future<void> _open(String? location) async {
    if (location == null) return;
    try {
      if (await ref.read(sessionProvider.future) == null || !mounted) return;
      await Future<void>.delayed(Duration.zero);
      if (mounted) ref.read(_routerProvider).go(location);
    } catch (_) {
      // The task opens from the app instead.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && ref.read(sessionProvider).value != null) {
      unawaited(ref.read(workspaceProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keeps saved accounts up to date with every token refresh, on any screen.
    ref.listen(accountsProvider, (_, _) {});
    // Keeps due-date reminders in step with the active account's tasks.
    ref.listen(reminderSyncProvider, (_, _) {});
    // Links this phone to the active account for push notifications.
    ref.listen(pushControllerProvider, (_, _) {});
    // Reports what happened to changes made offline, once they are sent.
    ref.listen(syncStatusProvider, (previous, status) {
      if (status.synced == 0 && status.failed.isEmpty) return;
      final message = status.failed.isNotEmpty
          ? '${status.failed.length} offline ${status.failed.length == 1 ? 'change' : 'changes'} could not be saved. '
            '${status.failed.first}'
          : 'Back online. ${status.synced} ${status.synced == 1 ? 'change' : 'changes'} synced.';
      _messenger.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      ref.read(syncStatusProvider.notifier).acknowledge();
    });
    ref.listen(workspaceSyncIssueProvider, (previous, issue) {
      if (!issue || ref.read(workspaceProvider).asData == null) return;
      _messenger.currentState?.showSnackBar(SnackBar(
        content: const Text('Could not refresh. Showing the last loaded workspace.'),
        action: SnackBarAction(label: 'Retry', onPressed: () => ref.read(workspaceProvider.notifier).refresh()),
      ));
    });
    return MaterialApp.router(
      title: 'TaskFlow',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      theme: taskFlowTheme(Brightness.light),
      darkTheme: taskFlowTheme(Brightness.dark),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(_routerProvider),
    );
  }
}

