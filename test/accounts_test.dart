import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/workspace/workspace_repository.dart';
import 'package:taskflow/features/auth/accounts.dart';
import 'package:taskflow/features/auth/auth_repository.dart';

import 'support/memory_preferences.dart';

void main() {
  late _FakeAuth auth;
  late MemoryPreferences preferences;
  late ProviderContainer container;

  setUp(() async {
    auth = _FakeAuth();
    preferences = MemoryPreferences();
    container = ProviderContainer(overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      preferencesProvider.overrideWithValue(preferences),
    ]);
    container.listen(accountsProvider, (_, _) {});
    await container.read(accountsProvider.future);
  });

  tearDown(() => container.dispose());

  List<String> saved() => [for (final a in container.read(accountsProvider).value!) a.email];

  test('every sign-in is saved and refreshed tokens replace old ones', () async {
    auth.signInAs(_account('a', 'token-a1'));
    auth.signInAs(_account('b', 'token-b1'));
    auth.signInAs(_account('b', 'token-b2'));
    await _settle();
    expect(saved(), ['a@test.dev', 'b@test.dev']);
    final stored = jsonDecode((await preferences.read(accountsPreferenceKey))!) as List;
    expect(stored.map((a) => (a as Map)['refresh_token']), ['token-a1', 'token-b2']);
  });

  test('switching restores the saved account', () async {
    auth.signInAs(_account('a', 'token-a1'));
    auth.signInAs(_account('b', 'token-b1'));
    await _settle();
    await container.read(accountsProvider.notifier).switchTo('a');
    expect(auth.active?.id, 'a');
    expect(auth.restored, ['token-a1']);
  });

  test('an account signed out elsewhere is removed when switching to it', () async {
    auth.signInAs(_account('a', 'token-a1'));
    auth.signInAs(_account('b', 'token-b1'));
    await _settle();
    auth.revoked.add('token-a1');
    await expectLater(
      container.read(accountsProvider.notifier).switchTo('a'),
      throwsA(isA<WorkspaceException>()),
    );
    expect(saved(), ['b@test.dev']);
    expect(auth.active?.id, 'b');
  });

  test('signing out moves to the next saved account', () async {
    auth.signInAs(_account('a', 'token-a1'));
    auth.signInAs(_account('b', 'token-b1'));
    await _settle();
    await container.read(accountsProvider.notifier).signOutCurrent();
    await _settle();
    expect(auth.revoked, contains('token-b1'));
    expect(auth.active?.id, 'a');
    expect(saved(), ['a@test.dev']);
  });

  test('saved accounts survive a restart and bad entries are skipped', () async {
    await preferences.write(accountsPreferenceKey, jsonEncode([
      _account('a', 'token-a1').toJson(),
      {'id': 'broken'},
      'not an account',
    ]));
    container.invalidate(accountsProvider);
    await container.read(accountsProvider.future);
    expect(saved(), ['a@test.dev']);
  });

  test('account initials come from the name, then the email', () {
    expect(_account('a', 't', name: 'Houssam Fahmy').initials, 'HF');
    expect(_account('ho', 't').initials, 'HO');
  });
}

SavedAccount _account(String id, String token, {String name = ''}) =>
    SavedAccount(id: id, email: '$id@test.dev', name: name, refreshToken: token);

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FakeAuth extends AuthRepository {
  _FakeAuth() : super(null);

  final _updates = StreamController<SavedAccount?>.broadcast();
  final _byToken = <String, SavedAccount>{};
  final revoked = <String>{};
  final restored = <String>[];
  SavedAccount? active;

  @override
  bool get isDemo => false;

  @override
  SavedAccount? currentAccount() => active;

  @override
  Stream<SavedAccount?> accountUpdates() => _updates.stream;

  void signInAs(SavedAccount account) {
    _byToken[account.refreshToken] = account;
    active = account;
    _updates.add(account);
  }

  @override
  Future<void> restore(String refreshToken) async {
    final account = _byToken[refreshToken];
    if (account == null || revoked.contains(refreshToken)) {
      throw const WorkspaceException('This account needs to sign in again.');
    }
    restored.add(refreshToken);
    active = account;
    _updates.add(account);
  }

  @override
  Future<void> signOut() async {
    if (active != null) revoked.add(active!.refreshToken);
    active = null;
    _updates.add(null);
  }
}
