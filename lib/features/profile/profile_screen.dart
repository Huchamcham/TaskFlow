import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/accounts.dart';
import '../auth/auth_repository.dart';
import '../push/push.dart';
import '../reminders/reminders.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _changingTheme = false;
  bool _signingOut = false;

  Future<void> _selectTheme(ThemeMode mode) async {
    setState(() => _changingTheme = true);
    await tryAction(context, () => ref.read(themeModeProvider.notifier).select(mode));
    if (mounted) setState(() => _changingTheme = false);
  }

  bool _switching = false;

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    await tryAction(context, ref.read(accountsProvider.notifier).signOutCurrent);
    if (mounted) setState(() => _signingOut = false);
  }

  Future<void> _switchTo(SavedAccount account) async {
    if (_switching) return;
    setState(() => _switching = true);
    await tryAction(context, () => ref.read(accountsProvider.notifier).switchTo(account.id));
    if (mounted) setState(() => _switching = false);
  }

  Future<void> _remove(SavedAccount account) async {
    final confirmed = await confirmAction(
      context,
      title: 'Remove ${account.email}?',
      message: 'It will no longer appear here. You can add it again at any time.',
      button: 'Remove',
    );
    if (confirmed && mounted) {
      await tryAction(context, () => ref.read(accountsProvider.notifier).remove(account.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider).value;
    final demo = ref.watch(authRepositoryProvider).isDemo;
    final workspace = ref.watch(workspaceProvider);
    final person = workspace.asData?.value.person(session?.id);
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          SurfaceCard(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                PersonAvatar(person, radius: 26),
                const SizedBox(width: 13),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(person?.displayName ?? 'Your profile', style: theme.textTheme.titleLarge),
                    if (session != null)
                      Text(session.email, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                  ],
                )),
              ]),
              const SizedBox(height: 12),
              if (workspace.isLoading)
                const LinearProgressIndicator()
              else if (workspace.hasError)
                TextButton.icon(
                  onPressed: () => ref.read(workspaceProvider.notifier).refresh(),
                  icon: const Icon(Icons.refresh_rounded), label: const Text('Retry loading profile'),
                )
              else if (person != null)
                OutlinedButton.icon(
                  onPressed: () => showDialog<void>(context: context, builder: (_) => _EditProfileDialog(person: person)),
                  icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile'),
                ),
            ],
          )),
          if (!demo) ...[
            const SizedBox(height: 16),
            _AccountsCard(
              activeId: session?.id,
              activeName: person?.displayName,
              activeEmail: session?.email,
              busy: _switching || _signingOut,
              onSwitch: _switchTo,
              onRemove: _remove,
            ),
          ],
          const SizedBox(height: 16),
          SurfaceCard(
            onTap: () => context.push('/companies'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.business_outlined, color: theme.colorScheme.primary),
              title: const Text('Companies'),
              subtitle: Text(switch (workspace.asData?.value.companies.length ?? 0) {
                0 => 'Create a company or join one with a code',
                1 => 'You belong to 1 company',
                final count => 'You belong to $count companies',
              }),
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ),
          const SizedBox(height: 25),
          Text('Appearance', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          SurfaceCard(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('App theme', style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Text('System follows your device settings.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              Wrap(spacing: 7, runSpacing: 6, children: [
                for (final (mode, label, icon) in const [
                  (ThemeMode.system, 'System', Icons.settings_brightness_outlined),
                  (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                  (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
                ])
                  ChoiceChip(
                    label: Text(label),
                    avatar: Icon(icon, size: 16),
                    showCheckmark: false,
                    selected: ref.watch(themeModeProvider) == mode,
                    onSelected: _changingTheme ? null : (_) => _selectTheme(mode),
                  ),
              ]),
            ],
          )),
          const SizedBox(height: 25),
          Text('Notifications', style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          const _RemindersCard(),
          const SizedBox(height: 24),
          if (demo)
            SurfaceCard(child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.phone_android_rounded, color: theme.colorScheme.primary),
              title: const Text('Demo workspace'),
              subtitle: const Text('Example projects and your changes are saved on this device.'),
            ))
          else
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
              onPressed: _signingOut ? null : _signOut,
              icon: const Icon(Icons.logout_rounded),
              label: Text(_signingOut ? 'Signing out…' : 'Sign out'),
            )),
        ],
      ),
    );
  }
}

class _RemindersCard extends ConsumerWidget {
  const _RemindersCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final timing = ref.watch(reminderTimingProvider).value ?? ReminderTiming.both;
    final time = ref.watch(reminderTimeProvider).value ?? defaultReminderTime;
    final shown = TimeOfDay(hour: time.hour, minute: time.minute).format(context);
    return SurfaceCard(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Due date reminders', style: theme.textTheme.titleMedium),
        const SizedBox(height: 3),
        Text(
          'At $shown for your tasks and the projects you work on that have a due date. '
          'Projects also remind you the day after their due date if tasks are still open.',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 7, runSpacing: 6, children: [
          for (final option in ReminderTiming.values)
            ChoiceChip(
              label: Text(option.label),
              showCheckmark: false,
              selected: timing == option,
              onSelected: (_) => tryAction(context, () => ref.read(reminderTimingProvider.notifier).select(option)),
            ),
        ]),
        const SizedBox(height: 6),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.schedule_rounded),
          title: const Text('Reminder time'),
          subtitle: const Text('Used for every reminder'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(shown, style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
            const Icon(Icons.chevron_right_rounded),
          ]),
          onTap: () async {
            final picked = await showTimePicker(
              context: context,
              initialTime: TimeOfDay(hour: time.hour, minute: time.minute),
              helpText: 'Remind me at',
            );
            if (picked != null && context.mounted) {
              await tryAction(context, () => ref.read(reminderTimeProvider.notifier)
                  .select((hour: picked.hour, minute: picked.minute)));
            }
          },
        ),
        const Divider(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Daily overdue summary'),
          subtitle: const Text('Every day at your reminder time: which of your projects have overdue work.'),
          value: ref.watch(overdueSummaryProvider).value ?? true,
          onChanged: (on) => tryAction(context, () => ref.read(overdueSummaryProvider.notifier).select(on)),
        ),
        if (ref.watch(pushBackendProvider) != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Activity notifications'),
            subtitle: const Text('When someone assigns you a task, comments, mentions you, or reviews your work.'),
            value: ref.watch(pushEnabledProvider).value ?? true,
            onChanged: (on) => tryAction(context, () => ref.read(pushEnabledProvider.notifier).select(on)),
          ),
        ],
      ],
    ));
  }
}

class _AccountsCard extends ConsumerWidget {
  const _AccountsCard({
    required this.activeId, required this.activeName, required this.activeEmail,
    required this.busy, required this.onSwitch, required this.onRemove,
  });

  final String? activeId;
  final String? activeName;
  final String? activeEmail;
  final bool busy;
  final void Function(SavedAccount) onSwitch;
  final void Function(SavedAccount) onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final saved = ref.watch(accountsProvider).value ?? const <SavedAccount>[];
    final active = saved.where((a) => a.id == activeId).firstOrNull;
    final others = [for (final a in saved) if (a.id != activeId) a];
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text('Accounts', style: theme.textTheme.titleMedium),
        ),
        if (busy) const Padding(
          padding: EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: LinearProgressIndicator(minHeight: 2),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: _AccountAvatar(
            initials: active?.initials ?? '?',
            avatarUrl: active?.avatarUrl,
          ),
          title: Text(activeName ?? active?.label ?? activeEmail ?? 'This account',
            maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: activeEmail == null ? null : Text(activeEmail!, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Icon(Icons.check_rounded, color: theme.colorScheme.primary, semanticLabel: 'Active account'),
        ),
        for (final account in others)
          ListTile(
            enabled: !busy,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: _AccountAvatar(initials: account.initials, avatarUrl: account.avatarUrl),
            title: Text(account.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(account.email, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => onSwitch(account),
            trailing: PopupMenuButton<String>(
              tooltip: 'Account options',
              enabled: !busy,
              onSelected: (_) => onRemove(account),
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'remove', child: Text('Remove from this device')),
              ],
            ),
          ),
        ListTile(
          enabled: !busy,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: const SizedBox(width: 40, child: Icon(Icons.add_rounded)),
          title: const Text('Add account'),
          onTap: () {
            ref.read(addingFromProvider.notifier).start(activeId);
            context.push('/login?add=1');
          },
        ),
      ]),
    );
  }
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar({required this.initials, this.avatarUrl});
  final String initials;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final image = avatarUrl == null ? null : NetworkImage(avatarUrl!);
    return CircleAvatar(
      radius: 20,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      foregroundImage: image,
      onForegroundImageError: image == null ? null : (_, _) {},
      child: Text(initials, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
    );
  }
}

class _EditProfileDialog extends ConsumerStatefulWidget {
  const _EditProfileDialog({required this.person});
  final Person person;

  @override
  ConsumerState<_EditProfileDialog> createState() => _EditProfileDialogState();
}

const _maxPhotoBytes = 5 * 1024 * 1024;
const _photoTypes = {'jpg', 'jpeg', 'png', 'webp', 'gif'};

class _EditProfileDialogState extends ConsumerState<_EditProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.person.name);
  late String? _photoUrl = widget.person.avatarUrl;
  Uint8List? _newPhoto;
  String? _newPhotoType;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choosePhoto() async {
    final file = await FilePicker.pickFile();
    if (file == null || !mounted) return;
    final extension = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : '';
    if (!_photoTypes.contains(extension)) {
      setState(() => _error = 'Choose a JPG, PNG, WebP, or GIF image.');
      return;
    }
    final length = file.lengthSync() ?? await file.length();
    if (length != null && length > _maxPhotoBytes) {
      setState(() => _error = 'Photos can be up to 5 MB.');
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > _maxPhotoBytes) {
        setState(() => _error = 'Photos can be up to 5 MB.');
        return;
      }
      setState(() {
        _newPhoto = bytes;
        _newPhotoType = mimeTypeFor(file.name);
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not read that image. Try another one.');
    }
  }

  void _removePhoto() => setState(() {
    _newPhoto = null;
    _photoUrl = null;
    _error = null;
  });

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    final actions = ref.read(workspaceProvider.notifier);
    final previous = widget.person.avatarUrl;
    try {
      var photo = _photoUrl;
      if (_newPhoto != null) photo = await actions.uploadAvatar(_newPhoto!, _newPhotoType!);
      await actions.updateProfile(_name.text.trim(), photo);
      // Clean up a photo this app uploaded before, once it is no longer used.
      if (previous != null && previous != photo) unawaited(actions.removeAvatar(previous));
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() { _error = friendlyError(error); _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ImageProvider? image = _newPhoto != null
        ? MemoryImage(_newPhoto!)
        : _photoUrl == null ? null : NetworkImage(_photoUrl!);
    final hasPhoto = image != null;
    return AlertDialog(
      scrollable: true,
      title: const Text('Edit profile'),
      content: Form(
        key: _form,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(
            radius: 44,
            backgroundColor: colors.primaryContainer,
            foregroundColor: colors.onPrimaryContainer,
            foregroundImage: image,
            onForegroundImageError: image == null ? null : (_, _) {},
            child: Text(widget.person.initials, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            TextButton.icon(
              onPressed: _busy ? null : _choosePhoto,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(hasPhoto ? 'Change photo' : 'Add photo'),
            ),
            if (hasPhoto)
              TextButton(onPressed: _busy ? null : _removePhoto, child: const Text('Remove')),
          ]),
          const SizedBox(height: 8),
          TextFormField(
            controller: _name,
            enabled: !_busy,
            maxLength: 80,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Full name'),
            validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter your name.',
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: colors.error)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
      ],
    );
  }
}
