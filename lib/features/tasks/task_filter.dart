import 'package:material_ui/material_ui.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../labels/labels.dart';

enum DueFilter {
  any('Any time'),
  overdue('Overdue'),
  today('Due today'),
  week('Next 7 days'),
  none('No due date');

  const DueFilter(this.label);
  final String label;
}

/// Stands for "nobody" in the assignee filter.
const unassignedId = '';

/// Text search plus filters for tasks. Empty sets mean "any".
class TaskFilter {
  const TaskFilter({
    this.query = '',
    this.assignees = const {},
    this.priorities = const {},
    this.statuses = const {},
    this.labelNames = const {},
    this.due = DueFilter.any,
  });

  final String query;
  final Set<String> assignees;
  final Set<Priority> priorities;
  final Set<TaskStatus> statuses;

  /// Labels are matched by name, so one filter works across projects.
  final Set<String> labelNames;
  final DueFilter due;

  /// Number of filters set, not counting the text search.
  int get count => [assignees, priorities, statuses, labelNames].where((set) => set.isNotEmpty).length +
      (due == DueFilter.any ? 0 : 1);

  bool get isEmpty => count == 0 && query.trim().isEmpty;

  TaskFilter copyWith({
    String? query, Set<String>? assignees, Set<Priority>? priorities,
    Set<TaskStatus>? statuses, Set<String>? labelNames, DueFilter? due,
  }) => TaskFilter(
    query: query ?? this.query,
    assignees: assignees ?? this.assignees,
    priorities: priorities ?? this.priorities,
    statuses: statuses ?? this.statuses,
    labelNames: labelNames ?? this.labelNames,
    due: due ?? this.due,
  );

  TaskFilter cleared() => TaskFilter(query: query);

  bool matches(Task task, Workspace workspace, {DateTime? now}) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
    if (words.isNotEmpty) {
      final labels = workspace.labelsOfTask(task.id).map((label) => label.name).join(' ');
      final haystack = '${task.title} ${task.description} $labels'.toLowerCase();
      if (!words.every(haystack.contains)) return false;
    }
    if (assignees.isNotEmpty && !assignees.contains(task.assigneeId ?? unassignedId)) return false;
    if (priorities.isNotEmpty && !priorities.contains(task.priority)) return false;
    if (statuses.isNotEmpty && !statuses.contains(task.status)) return false;
    if (labelNames.isNotEmpty) {
      final names = workspace.labelsOfTask(task.id).map((label) => label.name.toLowerCase()).toSet();
      if (!labelNames.any((name) => names.contains(name.toLowerCase()))) return false;
    }
    final today = calendarDay(now ?? DateTime.now());
    final dueDate = task.dueDate;
    return switch (due) {
      DueFilter.any => true,
      DueFilter.none => dueDate == null,
      DueFilter.overdue => dueDate != null && dueDate.isBefore(today) && !task.isDone,
      DueFilter.today => dueDate == today,
      DueFilter.week => dueDate != null && !dueDate.isBefore(today) &&
          dueDate.isBefore(today.add(const Duration(days: 7))),
    };
  }
}

/// Opens the filter sheet. [people] and [labels] limit the choices to what is relevant.
Future<TaskFilter?> showTaskFilterSheet(BuildContext context, {
  required TaskFilter filter,
  required List<Person> people,
  required List<Label> labels,
}) => showModalBottomSheet<TaskFilter>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _FilterSheet(filter: filter, people: people, labels: labels),
);

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.filter, required this.people, required this.labels});

  final TaskFilter filter;
  final List<Person> people;
  final List<Label> labels;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late TaskFilter _filter = widget.filter;

  Set<T> _toggle<T>(Set<T> set, T value) => set.contains(value) ? ({...set}..remove(value)) : {...set, value};

  Widget _section(String title, List<Widget> chips) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 7, runSpacing: 7, children: chips),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    // Labels with the same name in different projects show once.
    final labelsByName = <String, Label>{
      for (final label in widget.labels) label.name.toLowerCase(): label,
    };
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
          child: Row(children: [
            Expanded(child: Text('Filters', style: Theme.of(context).textTheme.titleLarge)),
            TextButton(
              onPressed: _filter.count == 0 ? null : () => setState(() => _filter = _filter.cleared()),
              child: const Text('Clear all'),
            ),
          ]),
        ),
        Expanded(child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 8, 20, 8), children: [
          _section('Assignee', [
            FilterChip(
              label: const Text('Unassigned'),
              selected: _filter.assignees.contains(unassignedId),
              onSelected: (_) => setState(() => _filter = _filter.copyWith(assignees: _toggle(_filter.assignees, unassignedId))),
            ),
            for (final person in widget.people)
              FilterChip(
                avatar: PersonAvatar(person, radius: 11),
                label: Text(person.displayName),
                selected: _filter.assignees.contains(person.id),
                onSelected: (_) => setState(() => _filter = _filter.copyWith(assignees: _toggle(_filter.assignees, person.id))),
              ),
          ]),
          _section('Due date', [
            for (final due in DueFilter.values)
              ChoiceChip(
                label: Text(due.label),
                selected: _filter.due == due,
                onSelected: (_) => setState(() => _filter = _filter.copyWith(due: due)),
              ),
          ]),
          _section('Priority', [
            for (final priority in Priority.values.reversed)
              FilterChip(
                label: Text(priority.label),
                selected: _filter.priorities.contains(priority),
                onSelected: (_) => setState(() => _filter = _filter.copyWith(priorities: _toggle(_filter.priorities, priority))),
              ),
          ]),
          _section('Status', [
            for (final status in TaskStatus.values)
              FilterChip(
                label: Text(status.label),
                selected: _filter.statuses.contains(status),
                onSelected: (_) => setState(() => _filter = _filter.copyWith(statuses: _toggle(_filter.statuses, status))),
              ),
          ]),
          if (labelsByName.isNotEmpty)
            _section('Labels', [
              for (final label in labelsByName.values)
                FilterChip(
                  label: LabelChip(label, dense: true),
                  selected: _filter.labelNames.any((name) => name.toLowerCase() == label.name.toLowerCase()),
                  onSelected: (_) => setState(() => _filter = _filter.copyWith(
                    labelNames: _filter.labelNames.any((name) => name.toLowerCase() == label.name.toLowerCase())
                        ? _filter.labelNames.where((name) => name.toLowerCase() != label.name.toLowerCase()).toSet()
                        : {..._filter.labelNames, label.name},
                  )),
                ),
            ]),
        ])),
        SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: SizedBox(width: double.infinity, child: FilledButton(
            onPressed: () => Navigator.pop(context, _filter),
            child: const Text('Show results'),
          )),
        )),
      ]),
    );
  }
}

/// A search field with a filter button, for the top of a task list.
class TaskSearchBar extends StatefulWidget {
  const TaskSearchBar({
    super.key, required this.filter, required this.onChanged, required this.onOpenFilters,
    this.hint = 'Search tasks', this.autofocus = false,
  });

  final TaskFilter filter;
  final ValueChanged<TaskFilter> onChanged;
  final VoidCallback onOpenFilters;
  final String hint;
  final bool autofocus;

  @override
  State<TaskSearchBar> createState() => _TaskSearchBarState();
}

class _TaskSearchBarState extends State<TaskSearchBar> {
  late final _text = TextEditingController(text: widget.filter.query);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.filter.count;
    return Row(children: [
      Expanded(child: TextField(
        controller: _text,
        autofocus: widget.autofocus,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: widget.hint,
          prefixIcon: const Icon(Icons.search_rounded),
          isDense: true,
          suffixIcon: _text.text.isEmpty ? null : IconButton(
            tooltip: 'Clear search',
            icon: const Icon(Icons.close_rounded),
            onPressed: () {
              _text.clear();
              widget.onChanged(widget.filter.copyWith(query: ''));
            },
          ),
        ),
        onChanged: (value) => widget.onChanged(widget.filter.copyWith(query: value)),
      )),
      const SizedBox(width: 8),
      Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: IconButton.filledTonal(
          tooltip: count == 0 ? 'Filters' : 'Filters ($count on)',
          onPressed: widget.onOpenFilters,
          icon: const Icon(Icons.tune_rounded),
        ),
      ),
    ]);
  }
}
