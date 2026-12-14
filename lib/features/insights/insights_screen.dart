import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import 'insights.dart';

/// Chart colours, validated for colour-blind separation on TaskFlow's light and dark surfaces.
class _ChartColors {
  const _ChartColors._(this.series, this.statuses, this.overdue);

  factory _ChartColors.of(BuildContext context) => Theme.of(context).brightness == Brightness.dark
      ? const _ChartColors._(Color(0xFF338CED),
          [Color(0xFF338CED), Color(0xFFE76624), Color(0xFF00A888), Color(0xFFD28E05)], Color(0xFFDC3C3D))
      : const _ChartColors._(Color(0xFF257DE0),
          [Color(0xFF257DE0), Color(0xFFF47230), Color(0xFF00B894), Color(0xFFF2A600)], Color(0xFFDC3C3D));

  /// One colour per task, in fixed status order.
  final Color series;
  final List<Color> statuses;

  /// Reserved for overdue work, always shown with an icon and label.
  final Color overdue;

  Color status(TaskStatus status) => statuses[status.index];
}

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key, this.projectId});

  final String? projectId;

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  late String? _projectId = widget.projectId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Insights')),
    body: WorkspaceGate(builder: (workspace) {
      final active = [for (final project in workspace.projects) if (!project.archived) project]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final selected = workspace.project(_projectId ?? '');
      final insights = computeInsights(workspace, projectId: selected?.id, now: DateTime.now());
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          DropdownButtonFormField<String?>(
            initialValue: selected?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Showing', prefixIcon: Icon(Icons.filter_list_rounded)),
            items: [
              const DropdownMenuItem(value: null, child: Text('All active projects')),
              if (selected != null && selected.archived)
                DropdownMenuItem(value: selected.id, child: Text('${selected.name} (archived)')),
              for (final project in active)
                DropdownMenuItem(value: project.id, child: Text(project.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) => setState(() => _projectId = id),
          ),
          const SizedBox(height: 14),
          if (insights.total == 0)
            const EmptyPanel(
              icon: Icons.insights_rounded,
              title: 'No tasks yet',
              message: 'Charts appear once there are tasks to count.',
            )
          else ...[
            _StatTiles(insights),
            const SizedBox(height: 14),
            _ChartCard(
              title: 'Completed per week',
              subtitle: 'Tasks marked done in each of the last ${insights.weeks.length} weeks',
              child: _WeeklyBars(insights.weeks),
            ),
            const SizedBox(height: 14),
            _ChartCard(
              title: 'Tasks by status',
              subtitle: '${insights.total} ${insights.total == 1 ? 'task' : 'tasks'} in total',
              child: _StatusBar(insights.byStatus),
            ),
            const SizedBox(height: 14),
            _ChartCard(
              title: 'Open tasks by person',
              subtitle: 'Who is holding unfinished work, most overdue first',
              child: insights.people.isEmpty
                  ? const Text('Everything is done.')
                  : _PeopleBars(insights.people),
            ),
            if (selected == null && insights.projects.length > 1) ...[
              const SizedBox(height: 14),
              _ChartCard(
                title: 'Project progress',
                subtitle: 'Share of each project\'s tasks that are done',
                child: _ProjectBars(insights.projects),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              'Subtasks are counted as part of their parent task.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ],
      );
    }),
  );
}

class _StatTiles extends StatelessWidget {
  const _StatTiles(this.insights);
  final Insights insights;

  @override
  Widget build(BuildContext context) {
    final colors = _ChartColors.of(context);
    final tiles = [
      ('Open', insights.open, Icons.radio_button_unchecked_rounded, null),
      ('Overdue', insights.overdue, Icons.error_outline_rounded, insights.overdue > 0 ? colors.overdue : null),
      ('In review', insights.inReview, Icons.rate_review_outlined, null),
      ('Done this week', insights.doneThisWeek, Icons.check_circle_outline_rounded, null),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final width = (constraints.maxWidth - 10) / 2;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (label, value, icon, accent) in tiles)
          SizedBox(width: width, child: SurfaceCard(child: Semantics(
            label: '$label: $value',
            excludeSemantics: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, size: 18, color: accent ?? Theme.of(context).colorScheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
              ]),
              const SizedBox(height: 6),
              Text('$value', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ))),
      ]);
    });
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.subtitle, required this.child});
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfaceCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: theme.textTheme.titleMedium),
      const SizedBox(height: 2),
      Text(subtitle, style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13)),
      const SizedBox(height: 16),
      child,
    ]));
  }
}

const _radius = Radius.circular(4);

class _WeeklyBars extends StatelessWidget {
  const _WeeklyBars(this.weeks);
  final List<WeekCount> weeks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _ChartColors.of(context);
    final local = MaterialLocalizations.of(context);
    final peak = weeks.fold(0, (most, week) => math.max(most, week.done));
    const plotHeight = 120.0;
    // Label only the latest week and the busiest one, not every bar.
    final labelled = {weeks.length - 1, if (peak > 0) weeks.indexWhere((week) => week.done == peak)};
    return Column(children: [
      SizedBox(
        height: plotHeight + 20,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (index, week) in weeks.indexed)
            Expanded(child: Tooltip(
              message: 'Week of ${local.formatShortMonthDay(week.start)}: ${week.done} done',
              child: Semantics(
                label: 'Week of ${local.formatShortMonthDay(week.start)}: ${week.done} tasks done',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (labelled.contains(index))
                      Text('${week.done}', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Container(
                      height: peak == 0 ? 0 : math.max(week.done == 0 ? 0 : 3, plotHeight * week.done / peak),
                      decoration: BoxDecoration(
                        color: colors.series,
                        borderRadius: const BorderRadius.vertical(top: _radius),
                      ),
                    ),
                  ]),
                ),
              ),
            )),
        ]),
      ),
      Divider(height: 1, thickness: 1, color: theme.colorScheme.outlineVariant),
      const SizedBox(height: 6),
      Row(children: [
        for (final (index, week) in weeks.indexed)
          Expanded(child: Text(
            index == weeks.length - 1
                ? 'This wk'
                // Every other week, leaving room beside "This wk".
                : (weeks.length - 1 - index).isEven && index < weeks.length - 2
                    ? local.formatShortMonthDay(week.start)
                    : '',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 11),
          )),
      ]),
    ]);
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar(this.counts);
  final Map<TaskStatus, int> counts;

  @override
  Widget build(BuildContext context) {
    final colors = _ChartColors.of(context);
    final total = counts.values.fold(0, (sum, count) => sum + count);
    final present = [for (final status in TaskStatus.values) if (counts[status]! > 0) status];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(
        label: [for (final status in present) '${status.label}: ${counts[status]}'].join(', '),
        excludeSemantics: true,
        child: ClipRRect(
          borderRadius: const BorderRadius.all(_radius),
          child: SizedBox(height: 22, child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (index, status) in present.indexed) ...[
              if (index > 0) const SizedBox(width: 2),
              Expanded(
                flex: math.max(1, (1000 * counts[status]! / total).round()),
                child: Tooltip(
                  message: '${status.label}: ${counts[status]}',
                  child: ColoredBox(color: colors.status(status)),
                ),
              ),
            ],
          ])),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 16, runSpacing: 8, children: [
        for (final status in TaskStatus.values)
          _LegendItem(
            color: colors.status(status),
            label: '${status.label} · ${counts[status]} (${total == 0 ? 0 : (100 * counts[status]! / total).round()}%)',
          ),
      ]),
    ]);
  }
}

class _PeopleBars extends StatelessWidget {
  const _PeopleBars(this.people);
  final List<PersonLoad> people;

  static const _shown = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _ChartColors.of(context);
    final shown = people.take(_shown).toList();
    final most = shown.fold(1, (max, person) => math.max(max, person.open));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 16, runSpacing: 8, children: [
        _LegendItem(color: colors.series, label: 'Open, not overdue'),
        _LegendItem(color: colors.overdue, label: 'Overdue', icon: Icons.error_outline_rounded),
      ]),
      const SizedBox(height: 14),
      for (final person in shown) ...[
        Semantics(
          label: '${person.name}: ${person.open} open, ${person.overdue} overdue',
          excludeSemantics: true,
          child: Tooltip(
            message: '${person.name}: ${person.open} open, ${person.overdue} overdue',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text(
                  person.overdue > 0 ? '${person.open} open · ${person.overdue} overdue' : '${person.open} open',
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13),
                ),
              ]),
              const SizedBox(height: 5),
              LayoutBuilder(builder: (context, constraints) {
                final full = constraints.maxWidth * person.open / most;
                final overdue = full * person.overdue / person.open;
                final rest = full - overdue - (person.overdue > 0 && person.overdue < person.open ? 2 : 0);
                return Row(children: [
                  if (person.overdue > 0)
                    Container(
                      width: overdue, height: 12,
                      decoration: BoxDecoration(
                        color: colors.overdue,
                        borderRadius: BorderRadius.horizontal(
                          left: _radius, right: person.overdue == person.open ? _radius : Radius.zero),
                      ),
                    ),
                  if (person.overdue > 0 && person.overdue < person.open) const SizedBox(width: 2),
                  if (person.overdue < person.open)
                    Container(
                      width: math.max(0, rest), height: 12,
                      decoration: BoxDecoration(
                        color: colors.series,
                        borderRadius: BorderRadius.horizontal(
                          left: person.overdue == 0 ? _radius : Radius.zero, right: _radius),
                      ),
                    ),
                ]);
              }),
            ]),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (people.length > _shown)
        Text('and ${people.length - _shown} more', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
    ]);
  }
}

class _ProjectBars extends StatelessWidget {
  const _ProjectBars(this.projects);
  final List<ProjectProgress> projects;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _ChartColors.of(context);
    return Column(children: [
      for (final item in projects) ...[
        Semantics(
          label: '${item.project.name}: ${item.done} of ${item.total} done',
          excludeSemantics: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(item.project.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text('${item.done} of ${item.total} done · ${(item.share * 100).round()}%',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13)),
            ]),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: const BorderRadius.all(_radius),
              child: LinearProgressIndicator(
                value: item.share,
                minHeight: 10,
                color: colors.series,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
    ]);
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label, this.icon});
  final Color color;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
    const SizedBox(width: 6),
    if (icon != null) ...[
      Icon(icon, size: 15, color: color),
      const SizedBox(width: 3),
    ],
    Text(label, style: const TextStyle(fontSize: 13)),
  ]);
}
