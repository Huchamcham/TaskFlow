import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';
import '../tasks/task_tile.dart';
import 'customize_home.dart';
import 'home_overview.dart';
import 'home_preferences.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountId = ref.watch(sessionProvider).value?.id;
    final preferences = accountId == null
        ? null
        : ref.watch(homePreferencesProvider(accountId));
    final settings = preferences?.value ?? const HomePreferences();

    Future<void> customize() async {
      if (accountId == null) return;
      final controller = ref.read(homePreferencesProvider(accountId).notifier);
      final layout = await customizeHome(context, settings.layout);
      if (context.mounted && layout != null) {
        await tryAction(context, () => controller.saveLayout(layout));
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Wordmark(),
        actions: [
          IconButton(
            tooltip: 'Ask the assistant',
            onPressed: () => context.push('/assistant'),
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: 'Search tasks',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Customize Home',
            onPressed: preferences?.hasValue == true ? customize : null,
            icon: const Icon(Icons.tune_rounded),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: accountId == null
          ? const LoadingRows()
          : WorkspaceGate(
              builder: (workspace) {
                final overview = HomeOverview(
                  workspace,
                  accountId,
                  settings,
                  DateTime.now(),
                );
                final controller = ref.read(
                  homePreferencesProvider(accountId).notifier,
                );
                return RefreshIndicator(
                  onRefresh: ref.read(workspaceProvider.notifier).refresh,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 25),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Welcome(
                                person: workspace.person(accountId),
                                now: overview.now,
                              ),
                              if (preferences?.hasError == true)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: OutlinedButton.icon(
                                    onPressed: () => ref.invalidate(
                                      homePreferencesProvider(accountId),
                                    ),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Reload Home settings'),
                                  ),
                                ),
                              if (settings.layout.visible.isEmpty)
                                EmptyPanel(
                                  icon: Icons.dashboard_customize_outlined,
                                  title: 'Your dashboard is clear',
                                  action: FilledButton.tonal(
                                    onPressed: customize,
                                    child: const Text('Choose cards'),
                                  ),
                                ),
                              for (final panel in settings.layout.visible) ...[
                                const SizedBox(height: 13),
                                _DashboardPanel(
                                  panel: panel,
                                  overview: overview,
                                  selectProject: (id) => tryAction(
                                    context,
                                    () => controller.selectProgressProject(id),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.person, required this.now});

  final Person? person;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final firstName =
        person?.name.trim().split(RegExp(r'\s+')).firstOrNull ?? '';
    final time = now.hour < 12
        ? 'morning'
        : now.hour < 18
        ? 'afternoon'
        : 'evening';
    final greeting = firstName.isEmpty
        ? 'Good $time'
        : 'Good $time, $firstName';
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.primaryContainer, colors.secondaryContainer],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(17, 18, 13, 18),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    MaterialLocalizations.of(context).formatFullDate(now),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Semantics(
                    header: true,
                    child: Text(
                      greeting,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Your profile',
              onPressed: () => context.go('/profile'),
              icon: PersonAvatar(person, radius: 21),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.panel,
    required this.overview,
    required this.selectProject,
  });

  final HomePanel panel;
  final HomeOverview overview;
  final ValueChanged<String> selectProject;

  @override
  Widget build(BuildContext context) {
    final (icon, content) = switch (panel) {
      HomePanel.attention => (
        Icons.notifications_active_outlined,
        _attention(context),
      ),
      HomePanel.delegated => (Icons.assignment_ind_outlined, _delegated(context)),
      HomePanel.drafts => (Icons.edit_note_rounded, _drafts(context)),
      HomePanel.recents => (Icons.history_rounded, _recents(context)),
      HomePanel.projects => (Icons.folder_open_rounded, _projects(context)),
      HomePanel.progress => (Icons.insights_rounded, _progress(context)),
      HomePanel.assigned => (Icons.task_alt_rounded, _myTasks(context)),
      HomePanel.mentions => (Icons.alternate_email_rounded, _mentions(context)),
    };
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconBadge(icon, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    panel.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          content,
        ],
      ),
    );
  }

  Widget _attention(BuildContext context) {
    final overdue = overview.overdueCount;
    final dueToday = overview.dueTodayCount;
    if (overdue + dueToday == 0) {
      return const _PanelNote(
        'You’re up to date. Nothing is overdue or due today.',
      );
    }
    final summary = [
      if (overdue > 0) '$overdue overdue',
      if (dueToday > 0) '$dueToday due today',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelNote(summary),
        TextButton(
          onPressed: () => context.go('/my-tasks'),
          child: const Text('Review my tasks'),
        ),
      ],
    );
  }

  Widget _drafts(BuildContext context) {
    final drafts = overview.draftComments;
    if (drafts.isEmpty) {
      return const _PanelNote('Unsent comments will appear here.');
    }
    return Column(
      children: [
        for (final entry in drafts)
          _HomeRow(
            leading: const Icon(Icons.mode_comment_outlined, size: 19),
            title: entry.task.title,
            subtitle: entry.draft.text.trim().isEmpty
                ? 'Unsent comment'
                : entry.draft.text.trim(),
            onTap: () => _openTask(context, entry.task, comment: 'draft'),
          ),
      ],
    );
  }

  Widget _recents(BuildContext context) {
    final tasks = overview.recentTasks;
    if (tasks.isEmpty) return const _PanelNote('Open a task to see it here.');
    return Column(
      children: [
        for (final task in tasks)
          _taskRow(
            context,
            task,
            subtitle: overview.workspace.project(task.projectId)?.name,
          ),
      ],
    );
  }

  Widget _projects(BuildContext context) {
    final projects = overview.projects;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (projects.isEmpty)
          const _PanelNote('Start a project to organize work for your team.'),
        for (final project in projects.take(3))
          _HomeRow(
            leading: const Icon(Icons.folder_outlined, size: 20),
            title: project.name,
            subtitle: _membersLabel(project),
            onTap: () => context.push('/projects/${project.id}'),
          ),
        Wrap(
          spacing: 5,
          children: [
            TextButton(
              onPressed: () => context.go('/projects'),
              child: const Text('All projects'),
            ),
            TextButton.icon(
              onPressed: () => context.push('/projects/new'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New project'),
            ),
          ],
        ),
      ],
    );
  }

  String _membersLabel(Project project) {
    final count = overview.workspace.memberships
        .where((member) => member.projectId == project.id)
        .length;
    return '$count ${count == 1 ? 'member' : 'members'}';
  }

  Widget _progress(BuildContext context) {
    final project = overview.progressProject;
    if (project == null) {
      return const _PanelNote('Create a project to track its weekly progress.');
    }
    final counts = overview.progress(project);
    final localizations = MaterialLocalizations.of(context);
    final from = localizations.formatShortMonthDay(overview.weekStart);
    final to = localizations.formatShortMonthDay(
      DateTime(
        overview.weekStart.year,
        overview.weekStart.month,
        overview.weekStart.day + 6,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButton<String>(
          value: project.id,
          isExpanded: true,
          items: [
            for (final option in overview.projects)
              DropdownMenuItem(
                value: option.id,
                child: Text(
                  option.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) {
            if (id != null) selectProject(id);
          },
        ),
        _PanelNote('$from – $to'),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final largeType = MediaQuery.textScalerOf(context).scale(14) > 23;
            final width = largeType
                ? constraints.maxWidth
                : (constraints.maxWidth - 12) / 3;
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (label, value) in [
                  ('Completed', counts.completed),
                  ('Overdue', counts.overdue),
                  ('Due', counts.due),
                ])
                  SizedBox(
                    width: width,
                    child: _ProgressValue(label: label, value: value),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.push('/insights?project=${Uri.encodeComponent(project.id)}'),
            icon: const Icon(Icons.bar_chart_rounded),
            label: const Text('See insights'),
          ),
        ),
      ],
    );
  }

  Widget _delegated(BuildContext context) {
    final tasks = overview.delegatedTasks;
    final waiting = overview.awaitingReviewCount;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelNote(
          tasks.isEmpty
              ? 'Tasks you assign to teammates will appear here.'
              : waiting == 0
                  ? '${tasks.length} open ${tasks.length == 1 ? 'task' : 'tasks'} with your teammates'
                  : '$waiting waiting for your review',
        ),
        for (final task in tasks.take(5))
          _HomeRow(
            leading: Icon(
              task.status == TaskStatus.inReview ? Icons.rate_review_rounded : Icons.person_outline_rounded,
              size: 20,
              color: task.status == TaskStatus.inReview ? colors.primary : null,
            ),
            title: task.title,
            subtitle: [
              overview.workspace.person(task.assigneeId)?.displayName ?? 'Teammate',
              if (task.status == TaskStatus.inReview) 'Ready for review' else task.status.label,
              if (overview.workspace.project(task.projectId) case final project?) project.name,
            ].join(' · '),
            onTap: () => _openTask(context, task),
          ),
        if (tasks.length > 5)
          _PanelNote('And ${tasks.length - 5} more. Search by assignee to see them all.'),
      ],
    );
  }

  Widget _myTasks(BuildContext context) {
    final tasks = overview.upcomingTasks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelNote(
          tasks.isEmpty
              ? 'You’re caught up on tasks due this week.'
              : 'Overdue and due this week',
        ),
        for (final task in tasks) _taskRow(context, task),
        TextButton(
          onPressed: () => context.go('/my-tasks'),
          child: const Text('All my tasks'),
        ),
      ],
    );
  }

  Widget _mentions(BuildContext context) {
    final mentions = overview.mentions;
    if (mentions.isEmpty) {
      return const _PanelNote('Comments that mention you will appear here.');
    }
    return Column(
      children: [
        for (final entry in mentions)
          _HomeRow(
            leading: PersonAvatar(
              overview.workspace.person(entry.comment.authorId),
              radius: 14,
            ),
            title: entry.task.title,
            subtitle: entry.comment.body,
            onTap: () =>
                _openTask(context, entry.task, comment: entry.comment.id),
          ),
      ],
    );
  }

  Widget _taskRow(BuildContext context, Task task, {String? subtitle}) {
    final dueDate = task.dueDate;
    return _HomeRow(
      leading: Icon(
        task.isDone
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        size: 20,
        color: task.isDone ? Theme.of(context).colorScheme.primary : null,
      ),
      title: task.title,
      subtitle: subtitle,
      detail: dueDate == null || subtitle != null
          ? null
          : DueLabel(date: dueDate, completed: task.isDone),
      onTap: () => _openTask(context, task),
    );
  }

  void _openTask(BuildContext context, Task task, {String? comment}) {
    final location = Uri(
      path: '/projects/${task.projectId}/tasks/${task.id}',
      queryParameters: comment == null ? null : {'comment': comment},
    );
    context.push(location.toString());
  }
}

class _HomeRow extends StatelessWidget {
  const _HomeRow({
    required this.leading,
    required this.title,
    this.subtitle,
    this.detail,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    minLeadingWidth: 24,
    leading: leading,
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle:
        detail ??
        (subtitle == null
            ? null
            : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis)),
    trailing: const Icon(Icons.chevron_right_rounded, size: 19),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    onTap: onTap,
  );
}

class _PanelNote extends StatelessWidget {
  const _PanelNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

class _ProgressValue extends StatelessWidget {
  const _ProgressValue({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 3),
        child: Column(
          children: [
            Text(
              '$value',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium,
            ),
          ],
        ),
      ),
    );
  }
}
