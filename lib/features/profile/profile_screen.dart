import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/auth_repository.dart';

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

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    await tryAction(context, ref.read(authRepositoryProvider).signOut);
    if (mounted) setState(() => _signingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider).value;
    final demo = ref.watch(authRepositoryProvider).isDemo;
    final workspace = ref.watch(workspaceProvider);
    final person = workspace.asData?.value.person(session?.id);
    return Scaffold(
      bottomNavigationBar: const WorkspaceTabs(selected: WorkspaceTab.profile),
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
