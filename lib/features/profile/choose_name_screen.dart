import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui.dart';
import '../../core/workspace/workspace_provider.dart';
import '../auth/accounts.dart';
import '../auth/auth_repository.dart';

/// True when the signed-in person has no name yet, such as a new Google account.
final needsNameProvider = Provider<bool>((ref) {
  final id = ref.watch(sessionProvider).value?.id;
  if (id == null) return false;
  final person = ref.watch(workspaceProvider).value?.person(id);
  return person != null && person.name.trim().isEmpty;
});

/// Shown once after a first Google sign-in so people pick the name teammates see.
class ChooseNameScreen extends ConsumerStatefulWidget {
  const ChooseNameScreen({super.key});

  @override
  ConsumerState<ChooseNameScreen> createState() => _ChooseNameScreenState();
}

class _ChooseNameScreenState extends ConsumerState<ChooseNameScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final id = ref.read(sessionProvider).value?.id;
      final photo = ref.read(workspaceProvider).value?.person(id)?.avatarUrl;
      await ref.read(workspaceProvider.notifier).updateProfile(_name.text.trim(), photo);
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final email = ref.watch(sessionProvider).value?.email;
    return Scaffold(
      body: SafeArea(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 490),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 36),
          child: Form(key: _form, child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(alignment: Alignment.centerLeft, child: Wordmark(large: true)),
              const SizedBox(height: 34),
              Text('What should we call you?', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 7),
              Text(
                'This is the name your teammates see on tasks and comments. You can change it later in Profile.',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              TextFormField(
                controller: _name,
                enabled: !_busy,
                autofocus: true,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name],
                decoration: const InputDecoration(labelText: 'Your name', counterText: ''),
                validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter your name.',
                onFieldSubmitted: (_) => _save(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 22),
              FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Continue')),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _busy ? null : () => tryAction(
                  context, ref.read(accountsProvider.notifier).signOutCurrent,
                ),
                child: Text(email == null ? 'Use a different account' : 'Not $email? Sign out'),
              ),
            ],
          )),
        ),
      ))),
    );
  }
}
