import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/accounts.dart';
import '../auth/auth_repository.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await tryAction(context, action);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _switchTo(SavedAccount account) =>
      _run(() => ref.read(accountsProvider.notifier).switchTo(account.id));

  Future<void> _remove(SavedAccount account) async {
    final confirmed = await confirmAction(
      context,
      title: 'Remove ${account.email}?',
      message: 'It will no longer appear here. You can add it again at any time.',
      button: 'Remove',
    );
    if (confirmed) await _run(() => ref.read(accountsProvider.notifier).remove(account.id));
  }

  Future<void> _signOut() => _run(() async {
    final accounts = ref.read(accountsProvider.notifier);
    final demo = ref.read(authRepositoryProvider).isDemo;
    await (demo ? ref.read(authRepositoryProvider).signOut() : accounts.signOutCurrent());
  });

  Future<void> _chooseTheme() async {
    final current = ref.read(themeModeProvider);
    final mode = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(child: RadioGroup<ThemeMode>(
        groupValue: current,
        onChanged: (mode) => Navigator.pop(context, mode),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final mode in ThemeMode.values)
            RadioListTile<ThemeMode>(value: mode, title: Text(_themeName(mode))),
          const SizedBox(height: 8),
        ]),
      )),
    );
    if (mode != null && mode != current) {
      await _run(() => ref.read(themeModeProvider.notifier).select(mode));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider).value;
    final demo = ref.watch(authRepositoryProvider).isDemo;
    final workspace = ref.watch(workspaceProvider);
    final person = workspace.asData?.value.person(session?.id);
    final saved = ref.watch(accountsProvider).value ?? const <SavedAccount>[];
    final others = [for (final account in saved) if (account.id != session?.id) account];
    final companies = workspace.asData?.value.companies.length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          const _SectionTitle('Account'),
          ListTile(
            leading: PersonAvatar(person, radius: 22),
            title: Text(person?.displayName ?? session?.email ?? 'Your account', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: session == null ? null : Text(session.email, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Icon(Icons.check_rounded, color: theme.colorScheme.primary, semanticLabel: 'Active account'),
          ),
          for (final account in others)
            ListTile(
              enabled: !_busy,
              leading: _AccountAvatar(account),
              title: Text(account.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(account.email, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => _switchTo(account),
              trailing: PopupMenuButton<String>(
                tooltip: 'Account options',
                enabled: !_busy,
                onSelected: (_) => _remove(account),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'remove', child: Text('Remove from this device')),
                ],
              ),
            ),
          if (demo)
            ListTile(
              leading: const SizedBox(width: 44, child: Icon(Icons.phone_android_rounded)),
              title: const Text('Demo workspace'),
              subtitle: const Text('Connect Supabase to add more accounts.'),
            )
          else
            ListTile(
              enabled: !_busy,
              leading: const SizedBox(width: 44, child: Icon(Icons.add_rounded, size: 28)),
              title: const Text('Add account'),
              onTap: () => context.push('/login?add=1'),
            ),
          const _SectionGap(),
          const _SectionTitle('Settings'),
          if (person != null)
            ListTile(
              enabled: !_busy,
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit profile'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showDialog<void>(context: context, builder: (_) => _EditProfileDialog(person: person)),
            )
          else if (workspace.hasError)
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Retry loading profile'),
              onTap: () => ref.read(workspaceProvider.notifier).refresh(),
            ),
          ListTile(
            leading: const Icon(Icons.business_outlined),
            title: const Text('Companies'),
            subtitle: Text(switch (companies) {
              0 => 'Create a company or join one with a code',
              1 => 'You belong to 1 company',
              final count => 'You belong to $count companies',
            }),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/companies'),
          ),
          ListTile(
            enabled: !_busy,
            leading: const Icon(Icons.brightness_6_outlined),
            title: const Text('Color mode'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_themeName(ref.watch(themeModeProvider)), style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded),
            ]),
            onTap: _chooseTheme,
          ),
          if (!demo) ...[
            const _SectionGap(),
            ListTile(
              enabled: !_busy,
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Sign out'),
              subtitle: Text(others.isEmpty
                  ? 'Sign out of ${session?.email ?? 'this account'}'
                  : 'Sign out of ${session?.email ?? 'this account'} and switch to ${others.first.email}'),
              onTap: _signOut,
            ),
          ],
        ],
      ),
    );
  }
}

String _themeName(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'System',
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
};

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    )),
  );
}

class _SectionGap extends StatelessWidget {
  const _SectionGap();

  @override
  Widget build(BuildContext context) => Container(
    height: 8,
    margin: const EdgeInsets.only(top: 8),
    color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
  );
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar(this.account);
  final SavedAccount account;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final url = account.avatarUrl;
    final image = url == null ? null : NetworkImage(url);
    return CircleAvatar(
      radius: 22,
      backgroundColor: colors.secondaryContainer,
      foregroundColor: colors.onSecondaryContainer,
      foregroundImage: image,
      onForegroundImageError: image == null ? null : (_, _) {},
      child: Text(account.initials, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
    );
  }
}

class _EditProfileDialog extends ConsumerStatefulWidget {
  const _EditProfileDialog({required this.person});
  final Person person;

  @override
  ConsumerState<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends ConsumerState<_EditProfileDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.person.name);
  late final _avatar = TextEditingController(text: widget.person.avatarUrl ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _avatar.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final avatar = _avatar.text.trim();
      await ref.read(workspaceProvider.notifier).updateProfile(_name.text.trim(), avatar.isEmpty ? null : avatar);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() { _error = friendlyError(error); _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Edit profile'),
    content: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(
          controller: _name,
          enabled: !_busy,
          maxLength: 80,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Full name'),
          validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter your name.',
        ),
        const SizedBox(height: 10),
        TextFormField(
          controller: _avatar,
          enabled: !_busy,
          maxLength: 2048,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'Avatar URL (optional)', counterText: ''),
          validator: (value) {
            final raw = value?.trim() ?? '';
            final uri = Uri.tryParse(raw);
            return raw.isEmpty || (uri?.scheme == 'https' && uri?.host.isNotEmpty == true)
                ? null : 'Use an HTTPS image URL.';
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
    ],
  );
}
