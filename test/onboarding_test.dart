import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/core/workspace/workspace_provider.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/home/home_screen.dart';
import 'package:taskflow/features/profile/profile_screen.dart';

import 'support/memory_preferences.dart';

void main() {
  testWidgets('people without a name choose one before using the app', (tester) async {
    _phone(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(MemoryPreferences()),
        initialThemeProvider.overrideWithValue(ThemeMode.light),
      ],
      child: const TaskFlowApp(),
    ));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
    await container.read(workspaceProvider.notifier).updateProfile('', null);
    await tester.pumpAndSettle();
    expect(find.text('What should we call you?'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your name.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Layla Hassan');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('adding an account returns to Profile once it signs in', (tester) async {
    _phone(tester);
    final auth = _SwitchableAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        preferencesProvider.overrideWithValue(MemoryPreferences()),
        initialThemeProvider.overrideWithValue(ThemeMode.light),
      ],
      child: const TaskFlowApp(),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add account'));
    await tester.pumpAndSettle();
    expect(find.text('Add another account'), findsOneWidget);

    auth.become(const Identity('second-user', 'second@test.dev'));
    await tester.pumpAndSettle();
    expect(find.text('Add another account'), findsNothing);
    expect(find.byType(ProfileScreen), findsOneWidget);
  });
}

class _SwitchableAuth extends AuthRepository {
  _SwitchableAuth() : super(null);

  final _sessions = StreamController<Identity?>.broadcast();
  Identity _current = const Identity(demoUserId, 'alex@taskflow.example');

  @override
  bool get isDemo => false;

  @override
  Stream<Identity?> sessions() async* {
    yield _current;
    yield* _sessions.stream;
  }

  void become(Identity identity) {
    _current = identity;
    _sessions.add(identity);
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
