import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/persistence/app_preferences.dart';
import '../../features/music_platform/domain/platform_session.dart';
import '../../features/music_platform/guest_platform.dart';
import '../../features/music_platform/music_platform_providers.dart';

/// Stable identifiers keep preferences independent of translated titles and
/// let a platform surface only shortcuts it can actually open.
enum WindowsSidebarItem {
  discover('发现', CupertinoIcons.compass, '/music/recommend'),
  functions('功能', CupertinoIcons.square_grid_2x2, '/music'),
  library('音乐库', Icons.library_music_outlined, '/music/library'),
  favorites(
    '收藏歌曲',
    Icons.favorite_border_rounded,
    '/music/library?view=favorites',
  ),
  recent('最近播放', Icons.history_rounded, '/music/library?view=recent'),
  local('本地音乐', Icons.folder_open_rounded, '/music/local'),
  downloads('下载', Icons.download_rounded, '/music/downloads'),
  fm('私人 FM', CupertinoIcons.antenna_radiowaves_left_right),
  daily('每日推荐', CupertinoIcons.calendar),
  cloud('音乐云盘', CupertinoIcons.cloud),
  charts('排行榜', CupertinoIcons.chart_bar),
  premium('精品歌单', CupertinoIcons.music_note_list),
  newReleases('新碟上架', CupertinoIcons.music_note_2),
  podcasts('播客热榜', CupertinoIcons.mic),
  replay('听歌回顾', CupertinoIcons.clock, '/music/replay'),
  recognize('听歌识曲', CupertinoIcons.waveform, '/music/recognize');

  const WindowsSidebarItem(this.title, this.icon, [this._route]);

  final String title;
  final IconData icon;
  final String? _route;
  String get route => _route ?? '/music/sidebar/$name';
  String label(MusicPlatform platform) =>
      this == functions && platform == MusicPlatform.qishui ? '音乐' : title;

  IconData iconFor(MusicPlatform platform) =>
      this == functions && platform == MusicPlatform.qishui
      ? CupertinoIcons.music_note_2
      : icon;

  bool supportedBy(MusicPlatform platform) => switch (this) {
    cloud || podcasts => platform == MusicPlatform.netease,
    favorites ||
    recent ||
    fm ||
    daily ||
    charts ||
    premium ||
    newReleases ||
    replay ||
    recognize => platform != MusicPlatform.qishui,
    _ => true,
  };

  bool get needsAccount => switch (this) {
    fm || daily || cloud || replay => true,
    _ => false,
  };

  bool get isLibraryItem => switch (this) {
    library || favorites || recent || local || downloads || cloud => true,
    _ => false,
  };
}

final windowsSidebarPlatformProvider = Provider<MusicPlatform>(
  (ref) =>
      ref.watch(
        platformAccountProvider.select((value) => value.value?.platform),
      ) ??
      ref.watch(activeGuestPlatformProvider) ??
      MusicPlatform.kugou,
);

final windowsSidebarProvider =
    NotifierProvider.family<
      WindowsSidebarPreferences,
      List<WindowsSidebarItem>,
      MusicPlatform
    >(WindowsSidebarPreferences.new);

/// The sidebar and editor share a single ordered list. An item removed from
/// the list remains available in the editor, and can be restored or re-added.
class WindowsSidebarPreferences extends Notifier<List<WindowsSidebarItem>> {
  WindowsSidebarPreferences(this.platform);
  final MusicPlatform platform;

  static const _initial = [
    WindowsSidebarItem.discover,
    WindowsSidebarItem.functions,
    WindowsSidebarItem.library,
    WindowsSidebarItem.favorites,
    WindowsSidebarItem.recent,
    WindowsSidebarItem.local,
    WindowsSidebarItem.downloads,
  ];

  String get _storageKey => 'windows.sidebar.items.v1.${platform.name}';
  List<WindowsSidebarItem> get defaults => [
    for (final item in _initial)
      if (item.supportedBy(platform)) item,
  ];

  @override
  List<WindowsSidebarItem> build() {
    final stored = ref
        .watch(sharedPreferencesProvider)
        .getStringList(_storageKey);
    if (stored == null) return List.unmodifiable(defaults);
    final byName = {
      for (final item in WindowsSidebarItem.values) item.name: item,
    };
    return List.unmodifiable(
      stored
          .map((name) => byName[name])
          .whereType<WindowsSidebarItem>()
          .where((item) => item.supportedBy(platform))
          .toSet(),
    );
  }

  void setVisible(WindowsSidebarItem item, bool visible) {
    if (!item.supportedBy(platform) || state.contains(item) == visible) return;
    _save(visible ? [...state, item] : state.where((entry) => entry != item));
  }

  void move(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final items = [...state];
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    _save(items);
  }

  void reset() => _save(defaults);

  void _save(Iterable<WindowsSidebarItem> items) {
    state = List.unmodifiable(items);
    unawaited(
      ref.read(sharedPreferencesProvider).setStringList(_storageKey, [
        for (final item in state) item.name,
      ]),
    );
  }
}
