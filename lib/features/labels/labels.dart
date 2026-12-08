import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';

/// Background and text colours for a label, tuned for light and dark themes.
(Color, Color) labelColors(LabelColor color, Brightness brightness) {
  final base = switch (color) {
    LabelColor.red => const Color(0xFFD93B3B),
    LabelColor.orange => const Color(0xFFE07A1F),
    LabelColor.yellow => const Color(0xFFC79A00),
    LabelColor.green => const Color(0xFF2E9E57),
    LabelColor.teal => const Color(0xFF16958F),
    LabelColor.blue => const Color(0xFF2F6FDB),
    LabelColor.purple => const Color(0xFF7B4DD8),
    LabelColor.pink => const Color(0xFFD1458E),
    LabelColor.grey => const Color(0xFF6B7280),
  };
  final dark = brightness == Brightness.dark;
  final background = Color.alphaBlend(base.withValues(alpha: dark ? 0.32 : 0.16), dark ? Colors.black : Colors.white);
  final ink = dark ? Color.lerp(base, Colors.white, 0.55)! : Color.lerp(base, Colors.black, 0.35)!;
  return (background, ink);
}

String colorName(LabelColor color) => '${color.name[0].toUpperCase()}${color.name.substring(1)}';

class LabelChip extends StatelessWidget {
  const LabelChip(this.label, {super.key, this.dense = false});

  final Label label;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (background, ink) = labelColors(label.color, theme.brightness);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 10, vertical: dense ? 2 : 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(99)),
      child: Text(
        label.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: (dense ? theme.textTheme.labelSmall : theme.textTheme.labelMedium)
            ?.copyWith(color: ink, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot(this.color, {this.selected = false, this.onTap});

  final LabelColor color;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (_, ink) = labelColors(color, theme.brightness);
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: colorName(color),
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: Container(
          width: 32, height: 32,
          decoration: BoxDecoration(
            color: ink,
            shape: BoxShape.circle,
            border: Border.all(color: selected ? theme.colorScheme.onSurface : Colors.transparent, width: 3),
          ),
          child: selected ? Icon(Icons.check_rounded, size: 16, color: theme.colorScheme.surface) : null,
        ),
      ),
    );
  }
}

/// Asks for a label's name and colour. Returns null when cancelled.
Future<(String, LabelColor)?> editLabelDialog(BuildContext context, {Label? label}) =>
    showDialog<(String, LabelColor)>(context: context, builder: (_) => _LabelDialog(label: label));

class _LabelDialog extends StatefulWidget {
  const _LabelDialog({this.label});
  final Label? label;

  @override
  State<_LabelDialog> createState() => _LabelDialogState();
}

class _LabelDialogState extends State<_LabelDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.label?.name ?? '');
  late LabelColor _color = widget.label?.color ?? LabelColor.blue;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, (_name.text.trim(), _color));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.label == null ? 'New label' : 'Edit label'),
    content: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextFormField(
        controller: _name, autofocus: true, maxLength: 40,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Label name', hintText: 'e.g. Bug'),
        validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter a label name.',
        onFieldSubmitted: (_) => _submit(),
      ),
      const SizedBox(height: 8),
      Text('Colour', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final color in LabelColor.values)
          _ColorDot(color, selected: color == _color, onTap: () => setState(() => _color = color)),
      ]),
      const SizedBox(height: 14),
      ValueListenableBuilder(
        valueListenable: _name,
        builder: (context, value, _) => LabelChip(Label('', '', value.text.trim().isEmpty ? 'Preview' : value.text.trim(), _color)),
      ),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _submit, child: const Text('Save')),
    ],
  );
}

/// Bottom sheet to pick a task's labels and manage the project's labels.
class TaskLabelsSheet extends ConsumerStatefulWidget {
  const TaskLabelsSheet({super.key, required this.task});
  final Task task;

  @override
  ConsumerState<TaskLabelsSheet> createState() => _TaskLabelsSheetState();
}

class _TaskLabelsSheetState extends ConsumerState<TaskLabelsSheet> {
  Set<String>? _selected;
  bool _saving = false;

  WorkspaceController get _actions => ref.read(workspaceProvider.notifier);

  Future<void> _create() async {
    final result = await editLabelDialog(context);
    if (result == null || !mounted) return;
    final (name, color) = result;
    String? id;
    final created = await tryAction(context, () async {
      id = await _actions.addLabel(widget.task.projectId, name, color);
    });
    if (created && id != null && mounted) setState(() => _selected = {...?_selected, id!});
  }

  Future<void> _edit(Label label) async {
    final result = await editLabelDialog(context, label: label);
    if (result == null || !mounted) return;
    final (name, color) = result;
    await tryAction(context, () => _actions.updateLabel(label.id, name, color));
  }

  Future<void> _delete(Label label) async {
    final confirmed = await confirmAction(context, title: 'Delete ${label.name}?',
      message: 'It is removed from every task in this project.', button: 'Delete label');
    if (!confirmed || !mounted) return;
    if (await tryAction(context, () => _actions.deleteLabel(label.id)) && mounted) {
      setState(() => _selected?.remove(label.id));
    }
  }

  Future<void> _save(Set<String> current, Set<String> chosen) async {
    if (chosen.length == current.length && chosen.containsAll(current)) {
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final saved = await tryAction(context, () => _actions.setTaskLabels(widget.task.id, chosen));
    if (saved) {
      navigator.pop();
    } else if (mounted) {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(workspaceProvider).asData?.value;
    if (workspace == null) return const SizedBox(height: 160, child: LoadingRows());
    final labels = workspace.projectLabels(widget.task.projectId);
    final current = workspace.labelsOfTask(widget.task.id).map((label) => label.id).toSet();
    final selected = (_selected ?? current).where((id) => labels.any((label) => label.id == id)).toSet();
    final theme = Theme.of(context);
    return SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Labels', style: theme.textTheme.titleLarge)),
          TextButton.icon(onPressed: _saving ? null : _create, icon: const Icon(Icons.add_rounded), label: const Text('New label')),
        ]),
        const SizedBox(height: 6),
        if (labels.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(
            'This project has no labels yet. Create one, such as Bug, Design, or Waiting.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          )),
        Flexible(child: ListView(shrinkWrap: true, children: [
          for (final label in labels)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: selected.contains(label.id),
              onChanged: _saving ? null : (value) => setState(() {
                final next = {...selected};
                if (value == true) { next.add(label.id); } else { next.remove(label.id); }
                _selected = next;
              }),
              title: Align(alignment: Alignment.centerLeft, child: LabelChip(label)),
              secondary: PopupMenuButton<bool>(
                tooltip: 'Options for ${label.name}',
                onSelected: (edit) => edit ? _edit(label) : _delete(label),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: true, child: Text('Edit label')),
                  PopupMenuItem(value: false, child: Text('Delete label')),
                ],
              ),
            ),
        ])),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _saving ? null : () => _save(current, selected),
          child: Text(_saving ? 'Saving…' : 'Done'),
        ),
      ]),
    ));
  }
}
