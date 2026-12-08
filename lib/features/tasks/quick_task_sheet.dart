import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';

Future<String?> quickAddTask(BuildContext context, {
  required String projectId, required List<Section> sections, required String sectionId,
}) => showModalBottomSheet<String>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => _QuickTaskSheet(
    projectId: projectId, sections: sections, sectionId: sectionId,
  ),
);

class _QuickTaskSheet extends ConsumerStatefulWidget {
  const _QuickTaskSheet({required this.projectId, required this.sections, required this.sectionId});

  final String projectId;
  final List<Section> sections;
  final String sectionId;

  @override
  ConsumerState<_QuickTaskSheet> createState() => _QuickTaskSheetState();
}

class _QuickTaskSheetState extends ConsumerState<_QuickTaskSheet> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  late String _section = widget.sectionId;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final id = await ref.read(workspaceProvider.notifier).addTask(
        projectId: widget.projectId, title: _title.text.trim(), sectionId: _section,
      );
      if (mounted) Navigator.pop(context, id);
    } catch (error) {
      if (mounted) setState(() { _error = friendlyError(error); _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(child: Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 24),
      child: Form(key: _form, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('New task', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 15),
          TextFormField(
            controller: _title, enabled: !_busy, autofocus: true,
            maxLength: 160, textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Task title', counterText: ''),
            validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter a task title.',
            onFieldSubmitted: (_) => _add(),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _section,
            decoration: const InputDecoration(labelText: 'Section'),
            isExpanded: true,
            items: [for (final section in widget.sections)
              DropdownMenuItem(value: section.id, child: Text(section.name, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (id) { if (id != null) _section = id; },
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _add, child: Text(_busy ? 'Adding…' : 'Add task')),
        ],
      )),
    ),
  ));
}
