import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../core/workspace/workspace.dart';
import 'auth_repository.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key, this.signUp = false});

  final bool signUp;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  var _busy = false;
  var _hidden = true;
  var _applyingTheme = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(authRepositoryProvider);
      if (widget.signUp) {
        final signedIn = await repository.signUp(_name.text, _email.text, _password.text);
        if (!signedIn && mounted) {
          await showDialog<void>(context: context, builder: (context) => AlertDialog(
            title: const Text('Check your inbox'),
            content: Text('Confirm your email at ${_email.text.trim()}, then come back to sign in.'),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Got it'))],
          ));
          if (mounted) context.go('/login');
        }
      } else {
        await repository.signIn(_email.text, _password.text);
      }
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    setState(() => _applyingTheme = true);
    await tryAction(context, () => ref.read(themeModeProvider.notifier).select(mode));
    if (mounted) setState(() => _applyingTheme = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(actions: [
        PopupMenuButton<ThemeMode>(
          tooltip: 'Appearance',
          enabled: !_applyingTheme,
          icon: const Icon(Icons.brightness_6_outlined),
          initialValue: ref.watch(themeModeProvider),
          onSelected: _setTheme,
          itemBuilder: (context) => const [
            PopupMenuItem(value: ThemeMode.system, child: Text('System')),
            PopupMenuItem(value: ThemeMode.light, child: Text('Light')),
            PopupMenuItem(value: ThemeMode.dark, child: Text('Dark')),
          ],
        ),
        const SizedBox(width: 10),
      ]),
      body: SafeArea(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 490),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 36),
          child: AutofillGroup(child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(alignment: Alignment.centerLeft, child: Wordmark(large: true)),
                const SizedBox(height: 34),
                Text(widget.signUp ? 'Create your account' : 'Welcome back', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 7),
                Text(widget.signUp ? 'Join your team and manage your projects.' : 'Sign in to your workspace.', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 22),
                if (widget.signUp) ...[
                  TextFormField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 80,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.name],
                    decoration: const InputDecoration(labelText: 'Full name', counterText: ''),
                    validator: (value) => value?.trim().isNotEmpty == true ? null : 'Enter your name.',
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: _email,
                  enabled: !_busy,
                  maxLength: 254,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'Email address', counterText: ''),
                  validator: (value) => validEmail(value ?? '') ? null : 'Enter a valid email address.',
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: _hidden,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: [widget.signUp ? AutofillHints.newPassword : AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: widget.signUp ? 'Use at least 8 characters.' : null,
                    suffixIcon: IconButton(
                      tooltip: _hidden ? 'Show password' : 'Hide password',
                      icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    ),
                  ),
                  validator: (value) => value == null || value.isEmpty
                      ? 'Enter your password.'
                      : widget.signUp && value.length < 8 ? 'Use at least 8 characters.' : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
                ],
                const SizedBox(height: 22),
                FilledButton(onPressed: _busy ? null : _submit, child: Text(
                  _busy ? 'Please wait…' : widget.signUp ? 'Create account' : 'Sign in',
                )),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: _busy ? null : () => context.go(widget.signUp ? '/login' : '/signup'),
                  child: Text(widget.signUp ? 'Already have an account? Sign in' : 'Create a TaskFlow account'),
                ),
              ],
            ),
          )),
        ),
      ))),
    );
  }
}
