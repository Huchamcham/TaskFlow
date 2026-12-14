import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

class ProjectForm extends ConsumerWidget {
  const ProjectForm({super.key, this.projectId, this.companyId});

  final String? projectId;

  /// Preselects a company when a project is created from a company's page.
  final String? companyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = projectId;
    final userId = ref.watch(sessionProvider).value?.id;
    return Scaffold(
      appBar: AppBar(title: Text(id == null ? 'New project' : 'Edit project')),
      body: WorkspaceGate(builder: (workspace) {
        if (id == null) {
          return _ProjectEditor(workspace: workspace, companyId: workspace.company(companyId)?.id);
        }
        final project = workspace.project(id);
        if (project == null || project.ownerId != userId) {
          return const Center(child: EmptyPanel(icon: Icons.lock_outline, title: 'Project editing is unavailable'));
        }
        return _ProjectEditor(key: ValueKey(project.id), workspace: workspace, project: project);
      }),
    );
  }
}

class _ProjectEditor extends ConsumerStatefulWidget {
  const _ProjectEditor({super.key, required this.workspace, this.project, this.companyId});

  final Workspace workspace;
  final Project? project;
  final String? companyId;

  @override
  ConsumerState<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends ConsumerState<_ProjectEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late final _description = TextEditingController(text: widget.project?.description ?? '');
  // Empty strings stand for "none" in the dropdowns.
  late String _company = widget.project?.companyId ?? widget.companyId ?? '';
  late String _branch = widget.project?.branchId ?? '';
  late String _department = widget.project?.departmentId ?? '';
  late DateTime? _due = widget.project?.dueDate;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  String? _value(String id) => id.isEmpty ? null : id;

  Future<void> _pickDue() async {
    final today = calendarDay(DateTime.now());
    final selected = await showDatePicker(
      context: context,
      initialDate: _due ?? today.add(const Duration(days: 14)),
      firstDate: DateTime(2000),
      lastDate: DateTime(2200, 12, 31),
      helpText: 'Project due date',
    );
    if (mounted && selected != null) setState(() => _due = selected);
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() { _saving = true; _error = null; });
    final actions = ref.read(workspaceProvider.notifier);
    final project = widget.project;
    final placementChanged = _value(_company) != project?.companyId ||
        _value(_branch) != project?.branchId ||
        _value(_department) != project?.departmentId;
    try {
      final id = project?.id ?? await actions.createProject(_name.text.trim(), _description.text.trim());
      if (project != null) {
        await actions.updateProject(project, name: _name.text.trim(), description: _description.text.trim());
      }
      if (_due != project?.dueDate) await actions.setProjectDueDate(id, _due);
      if (placementChanged) {
        await actions.setProjectCompany(id,
          companyId: _value(_company), branchId: _value(_branch), departmentId: _value(_department));
      }
      if (!mounted) return;
      if (project == null) {
        context.go('/projects/$id');
      } else {
        context.pop();
      }
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    final companies = workspace.companiesByName();
    final companyKnown = _company.isEmpty || companies.any((company) => company.id == _company);
    final branches = _company.isEmpty ? <Branch>[] : workspace.companyBranches(_company);
    final departments = _company.isEmpty ? <Department>[] : workspace.companyDepartments(_company);
    return SafeArea(child: Form(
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
          const SizedBox(height: 11),
          InputDecorator(
            decoration: const InputDecoration(labelText: 'Due date (optional)', prefixIcon: Icon(Icons.event_outlined)),
            child: Row(children: [
              Expanded(child: Text(
                _due == null ? 'No due date' : MaterialLocalizations.of(context).formatMediumDate(_due!),
              )),
              if (_due != null)
                IconButton(
                  tooltip: 'Clear due date',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _saving ? null : () => setState(() => _due = null),
                ),
              TextButton(onPressed: _saving ? null : _pickDue, child: Text(_due == null ? 'Set' : 'Change')),
            ]),
          ),
          if (companies.isNotEmpty) ...[
            const SizedBox(height: 11),
            DropdownButtonFormField<String>(
              key: const ValueKey('project-company'),
              initialValue: companyKnown ? _company : '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Company'),
              items: [
                const DropdownMenuItem(value: '', child: Text('Personal project (no company)')),
                for (final company in companies)
                  DropdownMenuItem(value: company.id, child: Text(company.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _saving ? null : (value) => setState(() {
                _company = value ?? '';
                _branch = '';
                _department = '';
              }),
            ),
            if (_company.isNotEmpty && companyKnown) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('project-branch-$_company'),
                initialValue: branches.any((branch) => branch.id == _branch) ? _branch : '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Branch (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Whole company')),
                  for (final branch in branches)
                    DropdownMenuItem(value: branch.id, child: Text(branch.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _saving ? null : (value) => setState(() => _branch = value ?? ''),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('project-department-$_company'),
                initialValue: departments.any((department) => department.id == _department) ? _department : '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Department (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('No department')),
                  for (final department in departments)
                    DropdownMenuItem(value: department.id, child: Text(department.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _saving ? null : (value) => setState(() => _department = value ?? ''),
              ),
            ],
          ],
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
}
