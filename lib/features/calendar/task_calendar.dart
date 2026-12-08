import 'package:material_ui/material_ui.dart';

import '../../core/workspace/workspace.dart';
import '../tasks/task_tile.dart';

/// A month grid that marks days with due tasks, and lists the selected day's tasks below.
class TaskCalendar extends StatefulWidget {
  const TaskCalendar({
    super.key,
    required this.tasks,
    required this.workspace,
    required this.onOpen,
    required this.onToggle,
    this.showProject = false,
    this.header,
  });

  final List<Task> tasks;
  final Workspace workspace;
  final void Function(Task) onOpen;
  final void Function(Task, bool) onToggle;
  final bool showProject;
  final Widget? header;

  @override
  State<TaskCalendar> createState() => _TaskCalendarState();
}

class _TaskCalendarState extends State<TaskCalendar> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late DateTime _selected = calendarDay(DateTime.now());

  void _shiftMonth(int delta) => setState(() {
    _month = DateTime(_month.year, _month.month + delta);
    final today = calendarDay(DateTime.now());
    _selected = today.year == _month.year && today.month == _month.month ? today : _month;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final byDay = <DateTime, List<Task>>{};
    for (final task in widget.tasks) {
      final due = task.dueDate;
      if (due != null) (byDay[calendarDay(due)] ??= []).add(task);
    }
    for (final list in byDay.values) {
      list.sort((a, b) => a.isDone == b.isDone ? a.title.compareTo(b.title) : (a.isDone ? 1 : -1));
    }
    final undated = widget.tasks.where((task) => task.dueDate == null && !task.isDone).length;
    final dayTasks = byDay[_selected] ?? const <Task>[];
    final projects = {for (final project in widget.workspace.projects) project.id: project.name};

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        if (widget.header != null) ...[widget.header!, const SizedBox(height: 8)],
        Row(children: [
          IconButton(tooltip: 'Previous month', onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
          Expanded(child: Text(
            localizations.formatMonthYear(_month),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          )),
          IconButton(tooltip: 'Next month', onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
        ]),
        const SizedBox(height: 4),
        _MonthGrid(
          month: _month,
          selected: _selected,
          byDay: byDay,
          onSelect: (day) => setState(() => _selected = day),
        ),
        const SizedBox(height: 14),
        Text(
          localizations.formatFullDate(_selected),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (dayTasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('Nothing due this day.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          ),
        for (final task in dayTasks)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: TaskTile(
              key: ValueKey(task.id),
              task: task,
              workspace: widget.workspace,
              projectName: widget.showProject ? projects[task.projectId] : null,
              onOpen: () => widget.onOpen(task),
              onToggle: (done) => widget.onToggle(task, done),
            ),
          ),
        if (undated > 0) ...[
          const SizedBox(height: 6),
          Text(
            '$undated open ${undated == 1 ? 'task has' : 'tasks have'} no due date and ${undated == 1 ? 'is' : 'are'} not shown.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({required this.month, required this.selected, required this.byDay, required this.onSelect});

  final DateTime month;
  final DateTime selected;
  final Map<DateTime, List<Task>> byDay;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final firstWeekday = localizations.firstDayOfWeekIndex; // 0 = Sunday
    final leading = (DateTime(month.year, month.month, 1).weekday % 7 - firstWeekday + 7) % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cells = ((leading + daysInMonth + 6) ~/ 7) * 7;
    final today = calendarDay(DateTime.now());
    final weekdayNames = [
      for (var i = 0; i < 7; i++) localizations.narrowWeekdays[(firstWeekday + i) % 7],
    ];

    return Column(children: [
      Row(children: [
        for (final name in weekdayNames)
          Expanded(child: Center(child: Text(name, style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          )))),
      ]),
      const SizedBox(height: 4),
      for (var row = 0; row < cells ~/ 7; row++)
        Row(children: [
          for (var column = 0; column < 7; column++)
            Expanded(child: () {
              final dayNumber = row * 7 + column - leading + 1;
              if (dayNumber < 1 || dayNumber > daysInMonth) return const SizedBox(height: 48);
              final day = DateTime(month.year, month.month, dayNumber);
              return _DayCell(
                day: day,
                tasks: byDay[day] ?? const [],
                isToday: day == today,
                isSelected: day == selected,
                onTap: () => onSelect(day),
              );
            }()),
        ]),
    ]);
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.tasks, required this.isToday, required this.isSelected, required this.onTap});

  final DateTime day;
  final List<Task> tasks;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final open = tasks.where((task) => !task.isDone).length;
    final overdue = open > 0 && day.isBefore(calendarDay(DateTime.now()));
    final label = MaterialLocalizations.of(context).formatMediumDate(day);
    return Semantics(
      button: true,
      selected: isSelected,
      label: tasks.isEmpty ? label : '$label, ${tasks.length} ${tasks.length == 1 ? 'task' : 'tasks'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 48,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            color: isSelected ? colors.primaryContainer : null,
            borderRadius: BorderRadius.circular(12),
            border: isToday && !isSelected ? Border.all(color: colors.primary, width: 1.5) : null,
          ),
          child: ExcludeSemantics(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${day.day}', style: TextStyle(
              fontWeight: isToday || isSelected ? FontWeight.w800 : FontWeight.w500,
              color: isSelected ? colors.onPrimaryContainer : colors.onSurface,
            )),
            const SizedBox(height: 3),
            if (tasks.isNotEmpty)
              Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < tasks.length.clamp(0, 3); i++)
                  Container(
                    width: 5, height: 5,
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tasks[i].isDone
                          ? colors.outline
                          : overdue ? colors.error : colors.primary,
                    ),
                  ),
              ])
            else
              const SizedBox(height: 5),
          ])),
        ),
      ),
    );
  }
}
