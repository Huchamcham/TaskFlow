import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/workspace/workspace.dart';
import '../tasks/task_tile.dart';

class ProjectBoard extends StatefulWidget {
  const ProjectBoard({
    super.key, required this.sections, required this.workspace, required this.sectionMenu,
    required this.onOpen, required this.onAdd, required this.onToggle, required this.onMove,
    this.visible,
    this.readOnly = false,
  });

  /// Viewers see the board without add buttons or dragging.
  final bool readOnly;

  /// When set, only cards that pass are shown.
  final bool Function(Task)? visible;

  final List<Section> sections;
  final Workspace workspace;
  final Widget Function(Section, int, int) sectionMenu;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onAdd;
  final void Function(String, bool) onToggle;
  final void Function(String, String, String?) onMove;

  @override
  State<ProjectBoard> createState() => _ProjectBoardState();
}

class _ProjectBoardState extends State<ProjectBoard> {
  final _horizontal = ScrollController();
  final _viewport = GlobalKey();
  Timer? _autoScroll;
  int _direction = 0;

  void _trackDrag(DragUpdateDetails event) {
    final box = _viewport.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final offset = box.globalToLocal(event.globalPosition).dx;
    final direction = offset < 45 ? -1 : offset > box.size.width - 45 ? 1 : 0;
    if (direction == _direction) return;
    _stopScroll();
    _direction = direction;
    if (direction == 0) return;
    _autoScroll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_horizontal.hasClients) return;
      final position = _horizontal.position;
      final step = (position.pixels + direction * 9).clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
      if (step != position.pixels) _horizontal.jumpTo(step);
    });
  }

  void _stopScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _direction = 0;
  }

  @override
  void dispose() {
    _stopScroll();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final width = math.min(318.0, math.max(150.0, constraints.maxWidth - 55));
      final compact = constraints.maxHeight < 330;
      return Column(children: [
        if (!compact) Padding(
          padding: const EdgeInsets.fromLTRB(21, 0, 20, 8),
          child: Align(alignment: Alignment.centerLeft, child: Text(
            'Hold a card to move it. Swipe to see more sections.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          )),
        ),
        Expanded(child: ListView.separated(
          key: _viewport,
          controller: _horizontal,
          padding: EdgeInsets.fromLTRB(20, 0, 20, compact ? 8 : 86),
          scrollDirection: Axis.horizontal,
          itemCount: widget.sections.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, index) => SizedBox(width: width, child: _column(context, index, width)),
        )),
      ]);
    });
  }

  Widget _column(BuildContext context, int index, double width) {
    final colors = Theme.of(context).colorScheme;
    final section = widget.sections[index];
    final filter = widget.visible;
    final tasks = widget.workspace.sectionTasks(section.id).where((task) => filter == null || filter(task)).toList();
    return Container(
      decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(19)),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.only(left: 13),
          child: Row(children: [
            Expanded(child: Text('${section.name} (${tasks.length})', style: Theme.of(context).textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis)),
            if (!widget.readOnly)
              IconButton(tooltip: 'Add task to ${section.name}', onPressed: () => widget.onAdd(section.id), icon: const Icon(Icons.add)),
            widget.sectionMenu(section, index, widget.sections.length),
          ]),
        ),
        Expanded(child: LayoutBuilder(builder: (context, constraints) => ListView(
          key: PageStorageKey('column-${section.id}'),
          primary: false,
          padding: const EdgeInsets.fromLTRB(9, 0, 9, 9),
          children: [
            for (final task in tasks)
              Padding(
                key: ValueKey(task.id),
                padding: const EdgeInsets.only(bottom: 8),
                child: _DropSlot(sectionId: section.id, beforeId: task.id, onMove: widget.onMove,
                  child: _draggable(task, width - 22)),
              ),
            _DropSlot(sectionId: section.id, onMove: widget.onMove, child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: tasks.isEmpty ? math.max(48.0, constraints.maxHeight - 13) : 48),
              child: Align(
                alignment: Alignment.topLeft,
                child: widget.readOnly ? const SizedBox.shrink() : TextButton.icon(
                  onPressed: () => widget.onAdd(section.id),
                  icon: const Icon(Icons.add_rounded), label: const Text('Add task'),
                ),
              ),
            )),
          ],
        ))),
      ]),
    );
  }

  Widget _draggable(Task task, double width) {
    final tile = TaskTile(
      task: task, workspace: widget.workspace,
      onOpen: () => widget.onOpen(task.id),
      onToggle: (done) => widget.onToggle(task.id, done),
    );
    if (widget.readOnly) return tile;
    return LongPressDraggable<String>(
      data: task.id,
      maxSimultaneousDrags: 1,
      onDragUpdate: _trackDrag,
      onDragEnd: (_) => _stopScroll(),
      feedback: SizedBox(width: width, child: Material(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(16), elevation: 7,
        child: Padding(padding: const EdgeInsets.all(16), child: Text(task.title)),
      )),
      childWhenDragging: Opacity(opacity: 0.35, child: tile),
      child: tile,
    );
  }
}

class _DropSlot extends StatelessWidget {
  const _DropSlot({required this.sectionId, required this.onMove, required this.child, this.beforeId});
  final String sectionId;
  final String? beforeId;
  final void Function(String, String, String?) onMove;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (event) => event.data != beforeId,
    onAcceptWithDetails: (event) => onMove(event.data, sectionId, beforeId),
    builder: (context, candidates, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: candidates.isEmpty ? Colors.transparent : Theme.of(context).colorScheme.primary, width: 2),
      ),
      child: child,
    ),
  );
}
