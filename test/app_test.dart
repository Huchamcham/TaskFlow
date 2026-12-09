import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/features/auth/auth_repository.dart';
import 'package:taskflow/features/home/home_preferences.dart';
import 'package:taskflow/features/home/home_screen.dart';
import 'package:taskflow/features/projects/project_board.dart';

import 'support/memory_preferences.dart';

void main() {
  testWidgets('profile theme applies immediately and is restored on restart', (
    tester,
  ) async {
    final preferences = MemoryPreferences();
    await _openDemo(tester, preferences);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Demo workspace'), findsOneWidget);
    expect(find.text('Add account'), findsNothing);
    await _pickTheme(tester, 'Dark');
    expect(
      Theme.of(tester.element(find.text('Color mode'))).brightness,
      Brightness.dark,
    );
    expect(await preferences.read(themePreferenceKey), 'dark');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await _openDemo(tester, preferences);
    expect(
      Theme.of(tester.element(find.byType(HomeScreen))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    await _pickTheme(tester, 'Light');
    expect(
      Theme.of(tester.element(find.text('Color mode'))).brightness,
      Brightness.light,
    );
    expect(await preferences.read(themePreferenceKey), 'light');
    await _pickTheme(tester, 'System');
    expect(await preferences.read(themePreferenceKey), 'system');
  });

  testWidgets('project list and board remember the last selected view', (
    tester,
  ) async {
    final preferences = MemoryPreferences();
    await _openDemo(tester, preferences);
    await _openProjects(tester);
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    expect(find.text('Draft launch announcement'), findsOneWidget);
    await tester.tap(find.text('Board'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectBoard), findsOneWidget);
    expect(await preferences.read('taskflow.view.launch'), 'board');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectBoard), findsOneWidget);
  });

  testWidgets(
    'quick add opens task details and title changes save automatically',
    (tester) async {
      final preferences = MemoryPreferences();
      await _openDemo(tester, preferences);
      await _openProjects(tester);
      await tester.tap(find.text('Product launch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New task'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Check the release');
      await tester.tap(find.text('Add task'));
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('task-title'));
      expect(title, findsOneWidget);
      await tester.enterText(title, 'Check the release checklist');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsOneWidget);
      expect(
        preferences.values.values.any(
          (value) => value.contains('Check the release checklist'),
        ),
        isTrue,
      );
    },
  );

  testWidgets('members can be viewed from a project', (tester) async {
    await _openDemo(tester, MemoryPreferences());
    await _openProjects(tester);
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Project members'));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsOneWidget);
    expect(find.text('Invite by email'), findsOneWidget);
  });

  testWidgets('Home preserves reordered and hidden cards after restart', (
    tester,
  ) async {
    final preferences = MemoryPreferences();
    await _openDemo(tester, preferences);
    expect(find.text('Draft comments'), findsOneWidget);
    await tester.tap(find.byTooltip('Customize Home'));
    await tester.pumpAndSettle();
    final recents = find.byTooltip('Reorder Recent tasks');
    final attention = find.byTooltip('Reorder Needs your attention');
    final start = tester.getCenter(recents);
    final destination = tester.getCenter(attention) - const Offset(0, 46);
    final drag = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 100));
    await drag.moveTo(start - const Offset(0, 26));
    await tester.pump(const Duration(milliseconds: 100));
    await drag.moveTo(destination);
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Draft comments'));
    await tester.tap(find.text('Save layout'));
    await tester.pumpAndSettle();
    expect(find.text('Draft comments'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await _openDemo(tester, preferences);
    expect(find.text('Draft comments'), findsNothing);
    await tester.tap(find.byTooltip('Customize Home'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey(HomePanel.recents))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey(HomePanel.drafts))).dy,
      ),
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Draft comments'),
          )
          .value,
      isFalse,
    );
  });

  testWidgets('a draft on Home reopens its comment and clears after posting', (
    tester,
  ) async {
    await _openDemo(tester, MemoryPreferences());
    await _openProjects(tester);
    await tester.tap(find.text('Product launch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft launch announcement'));
    await tester.pumpAndSettle();

    final composer = find.widgetWithText(TextField, 'Write a comment');
    await tester.ensureVisible(composer);
    await tester.enterText(composer, 'Check the release date with Sam');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Home');

    final draft = find.text('Check the release date with Sam');
    await tester.scrollUntilVisible(draft, 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(draft), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(draft, findsOneWidget);
    await tester.tap(draft);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(composer).controller?.text,
      'Check the release date with Sam',
    );

    final mention = find.byTooltip('Mention teammate');
    await tester.ensureVisible(mention);
    await tester.tap(mention);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Lee').last);
    await tester.pumpAndSettle();
    final post = find.widgetWithText(FilledButton, 'Post comment');
    await tester.ensureVisible(post);
    await tester.tap(post);
    await tester.pumpAndSettle();
    expect(find.text('@Sam Lee'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Unsent comments will appear here.'), findsOneWidget);
  });

  testWidgets('signed-out visitors see a sign-in form with validation', (
    tester,
  ) async {
    _setPhoneSize(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(const _SignedOut()),
        ],
        child: const TaskFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
  });
}

class _SignedOut extends AuthRepository {
  const _SignedOut() : super(null);

  @override
  bool get isDemo => false;

  @override
  Stream<Identity?> sessions() => Stream.value(null);
}

Future<void> _pickTheme(WidgetTester tester, String name) async {
  await tester.tap(find.text('Color mode'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(RadioListTile<ThemeMode>, name));
  await tester.pumpAndSettle();
}

void _setPhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openDemo(
  WidgetTester tester,
  MemoryPreferences preferences,
) async {
  _setPhoneSize(tester);
  final saved = themeModeFromKey(await preferences.read(themePreferenceKey));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(preferences),
        initialThemeProvider.overrideWithValue(saved),
      ],
      child: const TaskFlowApp(),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(HomeScreen), findsOneWidget);
}

Future<void> _openProjects(WidgetTester tester) => _tapTab(tester, 'Projects');

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(NavigationDestination, label));
  await tester.pumpAndSettle();
}
