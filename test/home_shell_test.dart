import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/core/theme.dart';
import 'package:taskflow/features/home/home_screen.dart';

import 'support/memory_preferences.dart';

void main() {
  testWidgets('the tab bar stays in place and tabs keep their state', (tester) async {
    await _openDemo(tester);
    final bar = tester.element(find.byType(NavigationBar));

    await tester.tap(find.widgetWithText(NavigationDestination, 'Projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();
    expect(find.text('No archived projects'), findsOneWidget);
    expect(tester.element(find.byType(NavigationBar)), same(bar), reason: 'the same bar, not a new one');

    await tester.tap(find.widgetWithText(NavigationDestination, 'My Tasks'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Projects'));
    await tester.pumpAndSettle();
    expect(find.text('No archived projects'), findsOneWidget, reason: 'the Projects tab remembers its view');
    expect(tester.element(find.byType(NavigationBar)), same(bar));
  });

  testWidgets('Home shows work I assigned, with reviews first', (tester) async {
    await _openDemo(tester);
    final card = find.text('Assigned by me');
    await tester.scrollUntilVisible(card, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('1 waiting for your review'), findsOneWidget);
    expect(find.text('Review the launch visuals'), findsWidgets);
  });

  test('the app theme is yellow', () {
    final light = taskFlowTheme(Brightness.light).colorScheme;
    final dark = taskFlowTheme(Brightness.dark).colorScheme;
    expect(HSVColor.fromColor(light.primary).hue, inInclusiveRange(35, 55));
    expect(HSVColor.fromColor(dark.primary).hue, inInclusiveRange(35, 55));
    expect(HSVColor.fromColor(light.primaryContainer).hue, inInclusiveRange(35, 55));
  });
}

Future<void> _openDemo(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      preferencesProvider.overrideWithValue(MemoryPreferences()),
      initialThemeProvider.overrideWithValue(ThemeMode.light),
    ],
    child: const TaskFlowApp(),
  ));
  await tester.pumpAndSettle();
  expect(find.byType(HomeScreen), findsOneWidget);
}
