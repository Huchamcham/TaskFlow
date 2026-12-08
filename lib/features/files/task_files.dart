import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

const _maxBytes = 25 * 1024 * 1024;

/// Brief files from the assigner, the assignee's completed work, and the review buttons.
class TaskFilesSection extends ConsumerStatefulWidget {
  const TaskFilesSection({super.key, required this.task, required this.workspace});

  final Task task;
  final Workspace workspace;

  @override
  ConsumerState<TaskFilesSection> createState() => _TaskFilesSectionState();
}

class _TaskFilesSectionState extends ConsumerState<TaskFilesSection> {
  FileKind? _uploading;
  bool _reviewing = false;

  WorkspaceController get _actions => ref.read(workspaceProvider.notifier);

  Future<void> _pick(FileKind kind) async {
    final file = await FilePicker.pickFile();
    if (file == null || !mounted) return;
    // Check the size before reading so a huge file is never loaded into memory.
    final length = file.lengthSync() ?? await file.length();
    if (length != null && length > _maxBytes) {
      if (mounted) showNotice(context, 'Files can be up to 25 MB.');
      return;
    }
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      if (mounted) showNotice(context, 'Could not read that file. Try another one.');
      return;
    }
    if (!mounted) return;
    if (bytes.length > _maxBytes) {
      showNotice(context, 'Files can be up to 25 MB.');
      return;
    }
    setState(() => _uploading = kind);
    final added = await tryAction(context, () => _actions.attachFile(widget.task, kind, file.name, bytes));
    if (mounted) {
      setState(() => _uploading = null);
      if (added) showNotice(context, '${file.name} attached.');
    }
  }

  Future<void> _open(TaskFile file) async {
    try {
      final link = await _actions.fileLink(file);
      final opened = await launchUrl(link, mode: LaunchMode.externalApplication);
      if (!opened && mounted) showNotice(context, 'No app on this phone can open ${file.name}.');
    } catch (error) {
      if (mounted) showNotice(context, friendlyError(error));
    }
  }

  Future<void> _remove(TaskFile file) async {
    final confirmed = await confirmAction(context, title: 'Remove ${file.name}?',
      message: 'The file is deleted for everyone in the project.', button: 'Remove file');
    if (confirmed && mounted) await tryAction(context, () => _actions.removeFile(file));
  }

  Future<void> _submit() async {
    final note = await _askNote(context,
      title: 'Submit for review',
      message: 'The person who assigned this task will review your work.',
      label: 'Note for the reviewer (optional)',
      submit: 'Submit',
      required: false,
    );
    if (note == null || !mounted) return;
    setState(() => _reviewing = true);
    final sent = await tryAction(context, () => _actions.submitTask(widget.task.id, note));
    if (mounted) {
      setState(() => _reviewing = false);
      if (sent) showNotice(context, 'Submitted for review.');
    }
  }

  Future<void> _review({required bool approve}) async {
    final note = approve
        ? ''
        : await _askNote(context,
            title: 'Send back',
            message: 'Say what needs to change. Your note is posted as a comment.',
            label: 'What needs to change',
            submit: 'Send back',
            required: true,
          );
    if (note == null || !mounted) return;
    setState(() => _reviewing = true);
    final done = await tryAction(context, () => _actions.reviewTask(widget.task.id, approve: approve, note: note));
    if (mounted) {
      setState(() => _reviewing = false);
      if (done) showNotice(context, approve ? 'Approved. The task is done.' : 'Sent back to the assignee.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = widget.task;
    final workspace = widget.workspace;
    final userId = ref.watch(sessionProvider).value?.id;
    final canEdit = workspace.canEdit(task.projectId, userId);
    final isAssignee = task.assigneeId != null && task.assigneeId == userId;
    final canReview = task.assignedBy == userId || workspace.project(task.projectId)?.ownerId == userId;
    final brief = workspace.taskFiles(task.id, FileKind.brief);
    final submitted = workspace.taskFiles(task.id, FileKind.submission);
    final assignee = workspace.person(task.assigneeId);
    final assigner = workspace.person(task.assignedBy);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Files', style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      _FileGroup(
        title: FileKind.brief.label,
        empty: 'No files attached.',
        files: brief,
        workspace: workspace,
        userId: userId,
        isOwner: workspace.project(task.projectId)?.ownerId == userId,
        onOpen: _open,
        onRemove: canEdit ? _remove : null,
        uploading: _uploading == FileKind.brief,
        onAdd: canEdit ? () => _pick(FileKind.brief) : null,
        addLabel: 'Attach file',
      ),
      if (canEdit && task.parentId == null)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Require a file to complete'),
          subtitle: const Text('The assignee must upload their work before submitting.'),
          value: task.requiresSubmission,
          onChanged: (value) => tryAction(context, () => _actions.updateTask(task.id, {'requires_submission': value})),
        ),
      if (task.assigneeId != null) ...[
        const SizedBox(height: 10),
        _FileGroup(
          title: FileKind.submission.label,
          empty: task.requiresSubmission
              ? '${isAssignee ? 'You need' : '${assignee?.displayName ?? 'The assignee'} needs'} to upload a file before submitting.'
              : 'Nothing uploaded yet.',
          files: submitted,
          workspace: workspace,
          userId: userId,
          isOwner: workspace.project(task.projectId)?.ownerId == userId,
          onOpen: _open,
          onRemove: canEdit ? _remove : null,
          uploading: _uploading == FileKind.submission,
          onAdd: isAssignee && canEdit && !task.isDone && task.status != TaskStatus.inReview
              ? () => _pick(FileKind.submission)
              : null,
          addLabel: 'Upload completed work',
        ),
      ],
      if (task.needsReview) ...[
        const SizedBox(height: 12),
        _ReviewPanel(
          task: task,
          assignee: assignee,
          assigner: assigner,
          isAssignee: isAssignee,
          canReview: canReview && canEdit,
          busy: _reviewing,
          onSubmit: _submit,
          onApprove: () => _review(approve: true),
          onSendBack: () => _review(approve: false),
        ),
      ],
    ]);
  }
}

class _FileGroup extends StatelessWidget {
  const _FileGroup({
    required this.title, required this.empty, required this.files, required this.workspace,
    required this.userId, required this.isOwner, required this.onOpen, required this.onRemove,
    required this.uploading, required this.onAdd, required this.addLabel,
  });

  final String title;
  final String empty;
  final List<TaskFile> files;
  final Workspace workspace;
  final String? userId;
  final bool isOwner;
  final void Function(TaskFile) onOpen;
  final void Function(TaskFile)? onRemove;
  final bool uploading;
  final VoidCallback? onAdd;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: theme.textTheme.titleSmall),
        if (files.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(empty,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
        for (final file in files)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(_iconFor(file.name)),
            title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${file.sizeLabel} · ${workspace.person(file.uploadedBy)?.displayName ?? 'Someone'}'),
            onTap: () => onOpen(file),
            trailing: onRemove != null && (file.uploadedBy == userId || isOwner)
                ? IconButton(tooltip: 'Remove ${file.name}', icon: const Icon(Icons.close_rounded), onPressed: () => onRemove!(file))
                : const Icon(Icons.open_in_new_rounded),
          ),
        if (onAdd != null)
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: uploading ? null : onAdd,
            icon: uploading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.attach_file_rounded),
            label: Text(uploading ? 'Uploading…' : addLabel),
          )),
      ]),
    );
  }
}

class _ReviewPanel extends StatelessWidget {
  const _ReviewPanel({
    required this.task, required this.assignee, required this.assigner, required this.isAssignee,
    required this.canReview, required this.busy, required this.onSubmit, required this.onApprove,
    required this.onSendBack,
  });

  final Task task;
  final Person? assignee;
  final Person? assigner;
  final bool isAssignee;
  final bool canReview;
  final bool busy;
  final VoidCallback onSubmit;
  final VoidCallback onApprove;
  final VoidCallback onSendBack;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reviewer = assigner?.displayName ?? 'the assigner';
    final (icon, message, actions) = switch (task.status) {
      TaskStatus.done => (Icons.verified_outlined, 'Approved and complete.', <Widget>[]),
      TaskStatus.inReview => canReview
          ? (Icons.rate_review_outlined, '${assignee?.displayName ?? 'The assignee'} submitted this for your review.', [
              FilledButton.icon(onPressed: busy ? null : onApprove, icon: const Icon(Icons.check_rounded), label: const Text('Approve')),
              OutlinedButton.icon(onPressed: busy ? null : onSendBack, icon: const Icon(Icons.undo_rounded), label: const Text('Send back')),
            ])
          : (Icons.hourglass_top_rounded, 'Waiting for $reviewer to review.', <Widget>[]),
      _ => isAssignee
          ? (Icons.send_outlined, '$reviewer assigned this to you. Submit it for review when you are done.', [
              FilledButton.icon(onPressed: busy ? null : onSubmit, icon: const Icon(Icons.send_rounded), label: const Text('Submit for review')),
            ])
          : (Icons.assignment_ind_outlined, '${assignee?.displayName ?? 'The assignee'} will submit this to $reviewer for review.', <Widget>[]),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: task.status == TaskStatus.inReview && canReview ? colors.tertiaryContainer : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ]),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ]),
    );
  }
}

IconData _iconFor(String name) {
  final extension = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (extension) {
    'pdf' => Icons.picture_as_pdf_outlined,
    'csv' || 'xls' || 'xlsx' => Icons.table_chart_outlined,
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'svg' => Icons.image_outlined,
    'doc' || 'docx' || 'txt' || 'md' => Icons.description_outlined,
    'zip' => Icons.folder_zip_outlined,
    'mp4' || 'mov' => Icons.movie_outlined,
    'mp3' || 'wav' => Icons.audiotrack_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// Asks for a note. Returns null when cancelled, or the (possibly empty) note.
Future<String?> _askNote(BuildContext context, {
  required String title, required String message, required String label,
  required String submit, required bool required,
}) => showDialog<String>(context: context, builder: (context) {
  final text = TextEditingController();
  final form = GlobalKey<FormState>();
  return AlertDialog(
    scrollable: true,
    title: Text(title),
    content: Form(key: form, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(message),
      const SizedBox(height: 12),
      TextFormField(
        controller: text, autofocus: true, minLines: 2, maxLines: 5, maxLength: 2000,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label),
        validator: (value) => required && (value?.trim().isEmpty ?? true) ? 'Add a note.' : null,
      ),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: () { if (form.currentState!.validate()) Navigator.pop(context, text.text.trim()); },
        child: Text(submit),
      ),
    ],
  );
});
