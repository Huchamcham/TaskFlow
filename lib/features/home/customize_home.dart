import 'package:material_ui/material_ui.dart';

import 'home_preferences.dart';

Future<HomeLayout?> customizeHome(BuildContext context, HomeLayout layout) =>
    showModalBottomSheet<HomeLayout>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      enableDrag: false,
      useSafeArea: true,
      builder: (context) => _CustomizeHomeSheet(layout: layout),
    );

class _CustomizeHomeSheet extends StatefulWidget {
  const _CustomizeHomeSheet({required this.layout});

  final HomeLayout layout;

  @override
  State<_CustomizeHomeSheet> createState() => _CustomizeHomeSheetState();
}

class _CustomizeHomeSheetState extends State<_CustomizeHomeSheet> {
  late final _order = widget.layout.order.toList();
  late final _hidden = {...widget.layout.hidden};

  void _reset() => setState(() {
    _order
      ..clear()
      ..addAll(HomePanel.values);
    _hidden.clear();
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionallySizedBox(
      heightFactor: 0.84,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Customize Home',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reset to default layout',
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 9),
              child: Text(
                'Reorder cards with the handles and use the switches to choose what appears.',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                buildDefaultDragHandles: false,
                onReorderItem: (oldIndex, newIndex) => setState(() {
                  final panel = _order.removeAt(oldIndex);
                  _order.insert(newIndex, panel);
                }),
                itemCount: _order.length,
                itemBuilder: (context, index) {
                  final panel = _order[index];
                  return SwitchListTile(
                    key: ValueKey(panel),
                    secondary: ReorderableDragStartListener(
                      index: index,
                      child: Tooltip(
                        message: 'Reorder ${panel.title}',
                        child: const SizedBox.square(
                          dimension: 44,
                          child: ColoredBox(
                            color: Colors.transparent,
                            child: Icon(Icons.drag_indicator_rounded),
                          ),
                        ),
                      ),
                    ),
                    title: Text(panel.title),
                    value: !_hidden.contains(panel),
                    onChanged: (visible) => setState(() {
                      if (visible) {
                        _hidden.remove(panel);
                      } else {
                        _hidden.add(panel);
                      }
                    }),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 9, 18, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(
                      context,
                      HomeLayout(
                        order: List.unmodifiable(_order),
                        hidden: Set.unmodifiable(_hidden),
                      ),
                    ),
                    child: const Text('Save layout'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
