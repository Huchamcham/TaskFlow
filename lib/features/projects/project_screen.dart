import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/device_preferences.dart';
import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';
import '../home/home_preferences.dart';
import '../tasks/quick_task_sheet.dart';
import '../tasks/task_filter.dart';
import '../tasks/task_tile.dart';
import 'project_board.dart';
import '../calendar/task_calendar.dart';

class ProjectScreen extends ConsumerStatefulWidget {
  const ProjectScreen({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends ConsumerState<ProjectScreen> {
  _ProjectView _view = _ProjectView.list;
  bool _pickedView = false;
  bool _showCompleted = false;
  bool _visitSaved = false;
  final _collapsed = <String>{};
  TaskFilter _filter = const TaskFilter();
  bool _searching = false;
  bool _canEdit = true;

  String get _route => '/projects/${widget.projectId}';
  String get _viewKey => 'taskflow.view.${widget.projectId}';
  WorkspaceController get _actions => ref.read(workspaceProvider.notifier);

  @override
  void initState() {
    super.initState();
    _loadView();
  }

  Future<void> _loadView() async {
    try {
      final saved = await ref.read(preferencesProvider).read(_viewKey);
      final view = _ProjectView.values.where((view) => view.name == saved).firstOrNull;
      if (mounted && !_pickedView && view != null) setState(() => _view = view);
    } catch (_) {
      // The list remains available when device preferences cannot be read.
    }
  }

  Future<void> _selectView(_ProjectView view) async {
    if (_view == view) return;
    setState(() { _view = view; _pickedView = true; });
    await tryAction(context, () => ref.read(preferencesProvider).write(_viewKey, view.name));
  }

  Future<void> _openFilters(Workspace workspace) async {
    final people = workspace.projectMembers(widget.projectId)
        .map((member) => workspace.person(member.userId))
        .nonNulls
        .toList();
    final result = await showTaskFilterSheet(context,
      filter: _filter, people: people, labels: workspace.projectLabels(widget.projectId));
    if (result != null && mounted) setState(() => _filter = result);
  }

  void _openTask(String id) => context.push('$_route/tasks/$id');

  Future<void> _quickAdd(List<Section> sections, String sectionId) async {
    final taskId = await quickAddTask(context, projectId: widget.projectId, sections: sections, sectionId: sectionId);
    if (mounted && taskId != null) _openTask(taskId);
  }

  Future<void> _addSection() async {
    final name = await requestText(context, title: 'New section', label: 'Section name', submitLabel: 'Add section');
    if (mounted && name != null) await tryAction(context, () => _actions.addSection(widget.projectId, name));
  }

  Future<void> _changeSection(_SectionAction action, Section section) async {
    switch (action) {
      case _SectionAction.rename:
        final name = await requestText(context, title: 'Rename section', label: 'Section name', submitLabel: 'Save', initial: section.name);
        if (mounted && name != null) await tryAction(context, () => _actions.renameSection(section.id, name));
      case _SectionAction.earlier:
        await tryAction(context, () => _actions.shiftSection(section.id, -1));
      case _SectionAction.later:
        await tryAction(context, () => _actions.shiftSection(section.id, 1));
      case _SectionAction.delete:
        final confirmed = await confirmAction(context, title: 'Delete ${section.name}?',
          message: 'Its tasks will move to the first remaining section.', button: 'Delete section');
        if (mounted && confirmed) await tryAction(context, () => _actions.deleteSection(section.id));
    }
  }

  Future<void> _projectAction(_ProjectAction action, Project project) async {
    switch (action) {
      case _ProjectAction.insights:
        await context.push<void>('/insights?project=${Uri.encodeComponent(project.id)}');
      case _ProjectAction.edit:
        await context.push<void>('$_route/edit');
      case _ProjectAction.archive:
        final changed = await tryAction(context, () => _actions.updateProject(project, archived: !project.archived));
        if (mounted && changed) showNotice(context, project.archived ? 'Project restored.' : 'Project archived. Find it under Archived.');
      case _ProjectAction.delete:
        final confirmed = await confirmAction(context, title: 'Delete ${project.name}?',
          message: 'This permanently deletes its sections, tasks, subtasks, and comments.', button: 'Delete project');
        if (!mounted || !confirmed) return;
        final removed = await tryAction(context, () => _actions.deleteProject(project.id));
        if (mounted && removed) context.go('/projects');
    }
  }

  Widget _sectionMenu(Section section, int index, int count) => !_canEdit ? const SizedBox.shrink() : PopupMenuButton<_SectionAction>(
    tooltip: 'Options for ${section.name}',
    onSelected: (action) => _changeSection(action, section),
    itemBuilder: (context) => [
      const PopupMenuItem(value: _SectionAction.rename, child: Text('Rename section')),
      PopupMenuItem(value: _SectionAction.earlier, enabled: index > 0, child: const Text('Move earlier')),
      PopupMenuItem(value: _SectionAction.later, enabled: index < count - 1, child: const Text('Move later')),
      PopupMenuItem(value: _SectionAction.delete, enabled: count > 1, child: const Text('Delete section')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(workspaceProvider).asData?.value;
    final project = workspace?.project(widget.projectId);
    if (project != null && !_visitSaved) {
      _visitSaved = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) recordHomeVisit(ref, project.id);
      });
    }
    final sections = workspace?.projectSections(widget.projectId) ?? [];
    final userId = ref.watch(sessionProvider).value?.id;
    _canEdit = workspace?.canEdit(widget.projectId, userId) ?? false;
    return Scaffold(
      appBar: AppBar(title: Text(project?.name ?? 'Project'), actions: [
        if (project != null) ...[
          IconButton(
            tooltip: 'Summarise with the assistant',
            icon: const Icon(Icons.auto_awesome_rounded),
            onPressed: () => context.push('/assistant?summarize=${project.id}'),
          ),
          IconButton(tooltip: 'Project members', icon: const Icon(Icons.group_outlined), onPressed: () => context.push('$_route/members')),
          PopupMenuButton<_ProjectAction>(
            tooltip: 'Project options',
            onSelected: (action) => _projectAction(action, project),
            itemBuilder: (context) => [
              const PopupMenuItem(value: _ProjectAction.insights, child: Text('Insights')),
              if (project.ownerId == userId) ...[
                const PopupMenuItem(value: _ProjectAction.edit, child: Text('Edit project')),
                PopupMenuItem(value: _ProjectAction.archive, child: Text(project.archived ? 'Restore project' : 'Archive project')),
                const PopupMenuItem(value: _ProjectAction.delete, child: Text('Delete project')),
              ],
            ],
          ),
        ],
      ]),
      body: WorkspaceGate(builder: (data) {
        if (project == null) {
          return Center(child: EmptyPanel(
            icon: Icons.folder_off_outlined, title: 'Project unavailable',
            message: 'It may have been removed or your access changed.',
            action: FilledButton.tonal(onPressed: () => context.go('/projects'), child: const Text('Go to projects')),
          ));
        }
        return _projectBody(project, sections, data);
      }),
      floatingActionButton: project == null || sections.isEmpty || !_canEdit ? null : FloatingActionButton.extended(
        heroTag: 'create-task',
        onPressed: () => _quickAdd(sections, sections.first.id),
        icon: const Icon(Icons.add_rounded), label: const Text('New task'),
      ),
    );
  }

  Widget _projectBody(Project project, List<Section> sections, Workspace workspace) {
    final colors = Theme.of(context).colorScheme;
    final tasks = workspace.projectTasks(project.id);
    final complete = tasks.where((task) => task.isDone).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 9),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (project.archived) const Chip(avatar: Icon(Icons.archive_outlined), label: Text('Archived')),
          if (project.description.isNotEmpty)
            Text(project.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.onSurfaceVariant)),
          Padding(
            padding: const EdgeInsets.only(top: 7, bottom: 9),
            child: Text('$complete of ${tasks.length} tasks complete', style: Theme.of(context).textTheme.labelMedium),
          ),
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SegmentedButton<_ProjectView>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _ProjectView.list, label: Text('List'), icon: Icon(Icons.format_list_bulleted_rounded)),
                ButtonSegment(value: _ProjectView.board, label: Text('Board'), icon: Icon(Icons.view_kanban_outlined)),
                ButtonSegment(value: _ProjectView.calendar, tooltip: 'Calendar', icon: Icon(Icons.calendar_month_outlined)),
              ],
              selected: {_view}, onSelectionChanged: (selection) => _selectView(selection.single),
            ),
            if (_canEdit) TextButton.icon(onPressed: _addSection, icon: const Icon(Icons.add), label: const Text('Section')),
            if (!_searching)
              Badge(
                isLabelVisible: _filter.count > 0,
                label: Text('${_filter.count}'),
                child: IconButton(
                  tooltip: 'Search and filter',
                  onPressed: () => setState(() => _searching = true),
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
          ]),
          if (_searching) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TaskSearchBar(
                filter: _filter,
                autofocus: _filter.isEmpty,
                hint: 'Search this project',
                onChanged: (filter) => setState(() => _filter = filter),
                onOpenFilters: () => _openFilters(workspace),
              )),
              IconButton(
                tooltip: 'Close search',
                onPressed: () => setState(() { _searching = false; _filter = const TaskFilter(); }),
                icon: const Icon(Icons.close_rounded),
              ),
            ]),
          ],
        ]),
      ),
      if (_view == _ProjectView.list)
        Align(alignment: Alignment.centerLeft, child: Padding(
          padding: const EdgeInsets.only(left: 20, bottom: 8),
          child: FilterChip(
            label: const Text('Show completed'), selected: _showCompleted,
            onSelected: (value) => setState(() => _showCompleted = value),
          ),
        )),
      Expanded(child: sections.isEmpty
        ? Center(child: EmptyPanel(icon: Icons.view_column_outlined, title: 'No sections yet',
          action: FilledButton.tonal(onPressed: _addSection, child: const Text('Add section'))))
        : _view == _ProjectView.calendar ? TaskCalendar(
          tasks: workspace.projectTasks(project.id)
              .where((task) => _filter.isEmpty || _filter.matches(task, workspace))
              .toList(),
          workspace: workspace,
          onOpen: (task) => _openTask(task.id),
          onToggle: (task, done) => tryAction(context, () => _actions.toggleTask(task.id, done)),
        )
        : _view == _ProjectView.board ? ProjectBoard(
          readOnly: !_canEdit,
          sections: sections, workspace: workspace, sectionMenu: _sectionMenu,
          onOpen: _openTask,
          onAdd: (id) => _quickAdd(sections, id),
          onToggle: (id, done) => tryAction(context, () => _actions.toggleTask(id, done)),
          onMove: (id, sectionId, beforeId) => tryAction(context, () => _actions.moveTask(id, sectionId, beforeId: beforeId)),
          visible: _filter.isEmpty ? null : (task) => _filter.matches(task, workspace),
        ) : _sectionList(sections, workspace)),
    ]);
  }

  Widget _sectionList(List<Section> sections, Workspace workspace) => RefreshIndicator(
    onRefresh: _actions.refresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 3, 20, 96),
      children: [for (final (index, section) in sections.indexed)
        _SectionList(
          section: section, workspace: workspace, menu: _sectionMenu(section, index, sections.length),
          expanded: !_collapsed.contains(section.id) || !_filter.isEmpty,
          // A filter on status decides for itself whether done tasks show.
          showCompleted: _showCompleted || _filter.statuses.isNotEmpty || _filter.query.trim().isNotEmpty,
          visible: _filter.isEmpty ? null : (task) => _filter.matches(task, workspace),
          toggle: () => setState(() {
            if (!_collapsed.remove(section.id)) _collapsed.add(section.id);
          }),
          onAdd: _canEdit ? () => _quickAdd(sections, section.id) : null, onOpen: _openTask,
          onDone: (id, value) => tryAction(context, () => _actions.toggleTask(id, value)),
        ),
      ],
    ),
  );
}

enum _ProjectView { list, board, calendar }
enum _SectionAction { rename, earlier, later, delete }
enum _ProjectAction { insights, edit, archive, delete }

class _SectionList extends StatelessWidget {
  const _SectionList({
    required this.section, required this.workspace, required this.menu,
    required this.expanded, required this.showCompleted, required this.toggle,
    required this.onAdd, required this.onOpen, required this.onDone, this.visible,
  });

  final bool Function(Task)? visible;

  final Section section;
  final Workspace workspace;
  final Widget menu;
  final bool expanded;
  final bool showCompleted;
  final VoidCallback toggle;
  final VoidCallback? onAdd;
  final ValueChanged<String> onOpen;
  final void Function(String, bool) onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filter = this.visible;
    final tasks = workspace.sectionTasks(section.id).where((task) => filter == null || filter(task)).toList();
    final visible = showCompleted ? tasks : tasks.where((task) => !task.isDone).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Semantics(
            expanded: expanded,
            child: InkWell(
              onTap: toggle,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  Icon(expanded ? Icons.expand_more_rounded : Icons.chevron_right_rounded),
                  const SizedBox(width: 5),
                  Flexible(child: Text(section.name, style: theme.textTheme.titleMedium)),
                  const SizedBox(width: 7),
                  Text('${visible.length}', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ),
          )),
          if (onAdd != null) IconButton(tooltip: 'Add task to ${section.name}', onPressed: onAdd, icon: const Icon(Icons.add_rounded)),
          menu,
        ]),
        if (expanded) ...[
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 5, 0, 5),
              child: Text(filter != null ? 'No matching tasks' : tasks.isEmpty ? 'No tasks yet' : 'All tasks completed', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
            ),
          for (final task in visible) ...[
            const SizedBox(height: 6),
            TaskTile(key: ValueKey(task.id), task: task, workspace: workspace,
              onOpen: () => onOpen(task.id), onToggle: (value) => onDone(task.id, value)),
          ],
        ],
      ]),
    );
  }
}
