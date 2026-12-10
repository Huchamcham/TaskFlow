import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/device_preferences.dart';
import '../../core/workspace/workspace_repository.dart';
import '../push/push.dart';
import 'auth_repository.dart';

const accountsPreferenceKey = 'taskflow.accounts.v1';

/// An account signed in on this device. The refresh token lets the app switch
/// back to it without asking for the password again. It is kept in the same
/// device storage Supabase already uses for the active session.
class SavedAccount {
  const SavedAccount({
    required this.id,
    required this.email,
    required this.refreshToken,
    this.name = '',
    this.avatarUrl,
  });

  final String id;
  final String email;
  final String name;
  final String? avatarUrl;
  final String refreshToken;

  String get label => name.trim().isNotEmpty ? name.trim() : email;

  String get initials {
    // Use the name, or the part of the email before the @.
    final source = name.trim().isNotEmpty ? name.trim() : email.split('@').first;
    final words = source.split(RegExp(r'[\s._-]+')).where((word) => word.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.substring(0, words.first.length < 2 ? 1 : 2).toUpperCase();
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  Map<String, Object?> toJson() => {
    'id': id, 'email': email, 'name': name, 'avatar_url': avatarUrl, 'refresh_token': refreshToken,
  };

  static SavedAccount? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], email = json['email'], token = json['refresh_token'];
    if (id is! String || email is! String || token is! String || id.isEmpty || token.isEmpty) return null;
    final name = json['name'], avatar = json['avatar_url'];
    return SavedAccount(
      id: id, email: email, refreshToken: token,
      name: name is String ? name : '',
      avatarUrl: avatar is String && avatar.isNotEmpty ? avatar : null,
    );
  }
}

/// The account that was active when "Add account" was tapped. Once a different
/// account signs in, the router leaves the sign-in page and returns to Profile.
final addingFromProvider = NotifierProvider<AddingFrom, String?>(AddingFrom.new);

class AddingFrom extends Notifier<String?> {
  @override
  String? build() => null;

  void start(String? accountId) => state = accountId;
}

final accountsProvider = AsyncNotifierProvider<AccountsController, List<SavedAccount>>(AccountsController.new);

class AccountsController extends AsyncNotifier<List<SavedAccount>> {
  late DevicePreferences _preferences;
  var _writes = Future<void>.value();

  AuthRepository get _auth => ref.read(authRepositoryProvider);

  @override
  Future<List<SavedAccount>> build() async {
    final auth = ref.watch(authRepositoryProvider);
    if (auth.isDemo) return const [];
    _preferences = ref.watch(preferencesProvider);
    final saved = await _load();
    // Every sign-in and token refresh updates the saved copy, so switching back
    // always uses the newest token.
    final updates = auth.accountUpdates().listen(
      (account) { if (account != null) unawaited(_remember(account)); },
      onError: (Object _, StackTrace _) {},
    );
    ref.onDispose(updates.cancel);
    return saved;
  }

  Future<List<SavedAccount>> _load() async {
    try {
      final raw = await _preferences.read(accountsPreferenceKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final item in decoded) ?SavedAccount.fromJson(item)];
    } catch (_) {
      return const [];
    }
  }

  Future<List<SavedAccount>> _current() async {
    try {
      return state.value ?? await future;
    } catch (_) {
      return const [];
    }
  }

  /// Writes happen one at a time, in order, so a quick refresh never loses to an older one.
  Future<void> _save(List<SavedAccount> Function(List<SavedAccount>) change) {
    final write = _writes.then((_) async {
      final next = change(await _current());
      state = AsyncData(List.unmodifiable(next));
      try {
        await _preferences.write(accountsPreferenceKey, jsonEncode([for (final a in next) a.toJson()]));
      } catch (_) {
        // The list still works for this session if the device refuses the write.
      }
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> _remember(SavedAccount account) => _save((accounts) {
    final index = accounts.indexWhere((saved) => saved.id == account.id);
    if (index < 0) return [...accounts, account];
    return [...accounts]..[index] = account;
  });

  Future<void> _forget(String id) => _save((accounts) => [
    for (final saved in accounts) if (saved.id != id) saved,
  ]);

  /// Switches to a saved account. If it was signed out elsewhere, it is removed.
  Future<void> switchTo(String id) async {
    final accounts = await _current();
    final target = accounts.where((saved) => saved.id == id).firstOrNull;
    if (target == null) throw const WorkspaceException('That account is no longer on this device.');
    final active = _auth.currentAccount();
    if (active?.id == id) return;
    if (active != null) await _remember(active);
    try {
      await _auth.restore(target.refreshToken);
    } on WorkspaceException {
      await _forget(id);
      throw WorkspaceException('${target.email} was signed out. Add it again to switch to it.');
    }
  }

  /// Removes a saved account that is not active. Its session ends when it expires.
  Future<void> remove(String id) async {
    if (_auth.currentAccount()?.id == id) return signOutCurrent();
    await _forget(id);
  }

  /// Signs out the active account, then opens the next saved one if there is one.
  Future<void> signOutCurrent() async {
    final active = _auth.currentAccount();
    // Stop this account's notifications on this phone while it can still ask the server.
    await ref.read(pushControllerProvider).beforeSignOut();
    await _auth.signOut();
    if (active != null) await _forget(active.id);
    for (final next in await _current()) {
      try {
        await _auth.restore(next.refreshToken);
        return;
      } on WorkspaceException {
        await _forget(next.id);
      }
    }
  }
}
