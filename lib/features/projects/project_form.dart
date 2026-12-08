import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class ProjectForm extends ConsumerWidget {
  const ProjectForm({super.key, this.projectId});

  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = projectId;
    final userId = ref.watch(sessionProvider).value?.id;
    return Scaffold(
      appBar: AppBar(title: Text(id == null ? 'New project' : 'Edit project')),
      body: id == null ? const _ProjectEditor() : WorkspaceGate(builder: (workspace) {
        final project = workspace.project(id);
        if (project == null || project.ownerId != userId) {
          return const Center(child: EmptyPanel(icon: Icons.lock_outline, title: 'Project editing is unavailable'));
        }
        return _ProjectEditor(key: ValueKey(project.id), project: project);
      }),
    );
  }
}

class _ProjectEditor extends ConsumerStatefulWidget {
  const _ProjectEditor({super.key, this.project});
  final Project? project;

  @override
  ConsumerState<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends ConsumerState<_ProjectEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late final _description = TextEditingController(text: widget.project?.description ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() { _saving = true; _error = null; });
    final actions = ref.read(workspaceProvider.notifier);
    final project = widget.project;
    try {
      if (project == null) {
        final id = await actions.createProject(_name.text.trim(), _description.text.trim());
        if (mounted) context.go('/projects/$id');
      } else {
        await actions.updateProject(project, name: _name.text.trim(), description: _description.text.trim());
        if (mounted) context.pop();
      }
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(child: Form(
    key: _form,
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextFormField(
          controller: _name,
          enabled: !_saving,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Project name'),
          validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter a project name.',
        ),
        const SizedBox(height: 11),
        TextFormField(
          controller: _description,
          enabled: !_saving,
          maxLength: 500,
          minLines: 3,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Description (optional)', alignLabelWithHint: true),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : widget.project == null ? 'Create project' : 'Save project'),
        ),
      ],
    ),
  ));
}
