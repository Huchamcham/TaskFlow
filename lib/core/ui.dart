import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'workspace/workspace.dart';
import 'workspace/workspace_provider.dart';
import 'workspace/workspace_repository.dart';

enum WorkspaceTab {
  home('/home'),
  projects('/projects'),
  tasks('/my-tasks'),
  profile('/profile');

  const WorkspaceTab(this.route);
  final String route;
}

class WorkspaceTabs extends StatelessWidget {
  const WorkspaceTabs({super.key, required this.selected, required this.onSelect});

  final WorkspaceTab selected;
  final ValueChanged<WorkspaceTab> onSelect;

  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: selected.index,
    onDestinationSelected: (index) => onSelect(WorkspaceTab.values[index]),
    destinations: const [
      NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Home'),
      NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder_rounded), label: 'Projects'),
      NavigationDestination(icon: Icon(Icons.check_circle_outline_rounded), selectedIcon: Icon(Icons.check_circle_rounded), label: 'My Tasks'),
      NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Profile'),
    ],
  );
}

class WorkspaceGate extends ConsumerWidget {
  const WorkspaceGate({super.key, required this.builder});

  final Widget Function(Workspace) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(workspaceProvider).when(
    data: builder,
    loading: () => const LoadingRows(),
    error: (_, _) => Center(child: EmptyPanel(
      icon: Icons.cloud_off_outlined,
      title: 'Could not load the workspace',
      message: 'Check your connection and try again.',
      action: FilledButton.tonal(
        onPressed: () => ref.read(workspaceProvider.notifier).refresh(),
        child: const Text('Retry'),
      ),
    )),
  );
}

class LoadingRows extends StatelessWidget {
  const LoadingRows({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Loading workspace',
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 24),
          for (var row = 0; row < 4; row++)
            Container(
              height: 68,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
        ],
      ),
    );
  }
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({
    super.key, required this.icon, required this.title, this.message, this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconBadge(icon),
          const SizedBox(height: 14),
          Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          if (message != null) ...[
            const SizedBox(height: 6),
            Text(message!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color, this.ink, this.size = 44});

  final IconData icon;
  final Color? color;
  final Color? ink;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color ?? colors.primaryContainer,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(icon, size: size * 0.53, color: ink ?? colors.onPrimaryContainer),
    );
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.large = false});

  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The app icon, so the logo matches the home screen.
        ClipRRect(
          borderRadius: BorderRadius.circular((large ? 48 : 35) * 0.24),
          child: Image.asset(
            'assets/brand/logo.png',
            width: large ? 48 : 35,
            height: large ? 48 : 35,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
          ),
        ),
        const SizedBox(width: 10),
        Flexible(child: Text(
          'TaskFlow',
          maxLines: 1,
          overflow: TextOverflow.fade,
          softWrap: false,
          style: large ? theme.textTheme.headlineMedium : theme.textTheme.titleLarge,
        )),
      ],
    );
  }
}

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.person, {super.key, this.radius = 16});

  final Person? person;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final url = person?.avatarUrl;
    final image = url == null || url.isEmpty ? null : NetworkImage(url);
    return Semantics(
      label: person?.displayName ?? 'Unassigned',
      image: true,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: colors.primaryContainer,
        foregroundColor: colors.onPrimaryContainer,
        foregroundImage: image,
        onForegroundImageError: image == null ? null : (_, _) {},
        child: ExcludeSemantics(child: person == null
          ? Icon(Icons.person_outline_rounded, size: radius * 1.12)
          : Text(person!.initials, style: TextStyle(fontSize: radius * 0.7, fontWeight: FontWeight.w800))),
      ),
    );
  }
}

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({super.key, required this.child, this.onTap, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}

void showNotice(BuildContext context, String message, {SnackBarAction? action}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}

String friendlyError(Object error) => error is WorkspaceException
    ? error.message
    : 'Could not complete the action. Check your connection and try again.';

Future<bool> tryAction(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
    return true;
  } catch (error) {
    if (context.mounted) showNotice(context, friendlyError(error));
    return false;
  }
}

Future<bool> confirmAction(BuildContext context, {
  required String title, required String message, required String button,
}) async => await showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(message),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
          foregroundColor: Theme.of(context).colorScheme.onError,
        ),
        onPressed: () => Navigator.pop(context, true),
        child: Text(button),
      ),
    ],
  ),
) ?? false;

Future<String?> requestText(BuildContext context, {
  required String title, required String label, required String submitLabel,
  String initial = '', int limit = 80, int lines = 1,
  TextInputType? keyboard, String? Function(String)? validate,
}) => showDialog<String>(
  context: context,
  builder: (context) => _TextDialog(
    title: title, label: label, submitLabel: submitLabel, initial: initial,
    limit: limit, lines: lines, keyboard: keyboard, validate: validate,
  ),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title, required this.label, required this.submitLabel,
    required this.initial, required this.limit, required this.lines,
    this.keyboard, this.validate,
  });

  final String title;
  final String label;
  final String submitLabel;
  final String initial;
  final int limit;
  final int lines;
  final TextInputType? keyboard;
  final String? Function(String)? validate;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _form = GlobalKey<FormState>();
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _text.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _text,
        autofocus: true,
        maxLength: widget.limit,
        minLines: widget.lines,
        maxLines: widget.lines == 1 ? 1 : widget.lines + 2,
        keyboardType: widget.keyboard,
        textInputAction: widget.lines == 1 ? TextInputAction.done : TextInputAction.newline,
        decoration: InputDecoration(labelText: widget.label),
        validator: (value) {
          final text = value?.trim() ?? '';
          if (text.isEmpty) return 'Enter ${widget.label.toLowerCase()}.';
          return widget.validate?.call(text);
        },
        onFieldSubmitted: widget.lines == 1 ? (_) => _submit() : null,
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _submit, child: Text(widget.submitLabel)),
    ],
  );
}
