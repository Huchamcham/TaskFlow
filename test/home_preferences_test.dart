import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/device_preferences.dart';
import 'package:taskflow/features/home/home_preferences.dart';

import 'support/memory_preferences.dart';

void main() {
  test(
    'home order and drafts survive reload and stay scoped to the account',
    () async {
      final preferences = MemoryPreferences();
      final first = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(first.dispose);
      final provider = homePreferencesProvider('alex');
      final actions = first.read(provider.notifier);
      await actions.saveLayout(
        const HomeLayout(
          order: [HomePanel.recents, ...HomePanel.values],
          hidden: {HomePanel.progress},
        ),
      );
      await actions.visit('launch', taskId: 'announce');
      await actions.visit('launch', taskId: 'brief');
      await actions.visit('launch', taskId: 'announce');
      await actions.saveDraft(
        'announce',
        CommentDraft(
          text: 'Waiting for review',
          mentionIds: const ['sam'],
          updatedAt: DateTime(2026, 12, 2),
        ),
      );

      final restarted = ProviderContainer(
        overrides: [preferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(restarted.dispose);
      final loaded = await restarted.read(provider.future);
      expect(loaded.layout.order.first, HomePanel.recents);
      expect(loaded.layout.order.toSet(), HomePanel.values.toSet());
      expect(loaded.layout.visible, isNot(contains(HomePanel.progress)));
      expect(loaded.recentTasks, ['announce', 'brief']);
      expect(loaded.drafts['announce']?.mentionIds, ['sam']);
      final other = await restarted.read(homePreferencesProvider('sam').future);
      expect(other.layout.order, HomePanel.values);
      expect(other.recentTasks, isEmpty);
      expect(other.drafts, isEmpty);
    },
  );
}
