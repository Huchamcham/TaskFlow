import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/workspace/workspace_repository.dart';

const demoUserId = 'demo-user';
const authCallback = 'com.hucham.taskflow://auth-callback';

final supabaseProvider = Provider<SupabaseClient?>((ref) => null);

class Identity {
  const Identity(this.id, this.email);

  final String id;
  final String email;
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(supabaseProvider)),
);

final sessionProvider = StreamProvider<Identity?>(
  (ref) => ref.watch(authRepositoryProvider).sessions(),
);

class AuthRepository {
  const AuthRepository(this._client);

  final SupabaseClient? _client;

  bool get isDemo => _client == null;

  Stream<Identity?> sessions() {
    final auth = _client?.auth;
    if (auth == null) {
      return Stream.value(const Identity(demoUserId, 'alex@taskflow.example'));
    }
    final controller = StreamController<Identity?>();
    StreamSubscription<AuthState>? subscription;
    Identity? identity(User? user) => user == null
        ? null
        : Identity(user.id, user.email ?? '');
    controller.onListen = () {
      controller.add(identity(auth.currentUser));
      subscription = auth.onAuthStateChange.listen(
        (event) => controller.add(identity(event.session?.user)),
        // Transient token refresh failures leave the existing session in place.
        // The workspace surfaces connection failures and an explicit retry.
        onError: (Object _, StackTrace _) {},
      );
    };
    controller.onCancel = () async { await subscription?.cancel(); };
    return controller.stream.distinct(
      (previous, next) => previous?.id == next?.id && previous?.email == next?.email,
    );
  }

  Future<void> signIn(String email, String password) async {
    try {
      await _client!.auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
    } on AuthException catch (error) {
      throw WorkspaceException(_authMessage(error));
    }
  }

  /// Returns false when the account is waiting for email confirmation.
  Future<bool> signUp(String name, String email, String password) async {
    try {
      final result = await _client!.auth.signUp(
        email: email.trim().toLowerCase(),
        password: password,
        data: {'full_name': name.trim()},
        emailRedirectTo: authCallback,
      );
      return result.session != null;
    } on AuthException catch (error) {
      throw WorkspaceException(_authMessage(error));
    }
  }

  Future<void> signOut() async {
    if (_client == null) return;
    try {
      await _client.auth.signOut(scope: SignOutScope.local);
    } on AuthException catch (error) {
      throw WorkspaceException(_authMessage(error));
    }
  }

  String _authMessage(AuthException error) => switch (error.code) {
    'invalid_credentials' => 'The email or password is incorrect.',
    'email_not_confirmed' => 'Confirm your email using the link in your inbox.',
    'user_already_exists' || 'email_exists' => 'Use the sign-in screen for this email.',
    'weak_password' => 'Use at least 8 characters and choose a stronger password.',
    'over_email_send_rate_limit' || 'over_request_rate_limit' =>
      'Too many attempts. Wait a moment and try again.',
    _ => 'Could not complete the request. Check your connection and try again.',
  };
}
