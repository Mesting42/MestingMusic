import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/app/windows/windows_sidebar_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows sidebar saves hidden items, shortcut order and platform defaults',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      ProviderContainer container() => ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      );
      final first = container();
      addTearDown(first.dispose);
      final netease = windowsSidebarProvider(MusicPlatform.netease);
      final defaultItems = first.read(netease);
      final edit = first.read(netease.notifier);
      edit.setVisible(WindowsSidebarItem.functions, false);
      edit.setVisible(WindowsSidebarItem.cloud, true);
      edit.setVisible(WindowsSidebarItem.fm, true);
      edit.setVisible(WindowsSidebarItem.daily, true);
      edit.move(first.read(netease).indexOf(WindowsSidebarItem.cloud), 0);
      final updated = first.read(netease);
      expect(updated.first, WindowsSidebarItem.cloud);
      expect(updated, isNot(contains(WindowsSidebarItem.functions)));

      final restored = container();
      addTearDown(restored.dispose);
      expect(restored.read(netease), updated);
      final kugou = windowsSidebarProvider(MusicPlatform.kugou);
      restored.read(kugou.notifier).setVisible(WindowsSidebarItem.cloud, true);
      expect(restored.read(kugou), defaultItems);
      restored.read(netease.notifier).reset();
      expect(restored.read(netease), defaultItems);
    },
  );
}
