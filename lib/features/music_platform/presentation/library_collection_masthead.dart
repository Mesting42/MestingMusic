import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_ranking_header.dart';

/// Library collections share public playlists' cover composition without
/// pretending that local history has remote comments or subscription counts.
class LibraryCollectionMasthead extends ConsumerWidget {
  const LibraryCollectionMasthead({
    required this.title,
    required this.cover,
    required this.total,
    this.toolbarActions = const [],
    this.detailAction,
    this.description,
    this.coverBuilder,
    this.actions = const [],
    this.countLabel,
    this.showCount = true,
    this.hidePlaylistPlatformLabel = false,
    this.onBack,
    this.showBackButton = true,
    this.search,
    this.showNavigation = true,
    super.key,
  });
  final String title, cover;
  final int total;

  /// Streaming sources report the loaded window, never a fabricated total.
  final String? countLabel;
  final bool showCount;
  final bool hidePlaylistPlatformLabel;
  final VoidCallback? onBack;
  final bool showBackButton;
  final Widget? search;
  final bool showNavigation;
  final List<Widget> toolbarActions;
  final Widget? detailAction;
  final String? description;
  final Widget Function(double size)? coverBuilder;
  final List<PlatformCollectionAction> actions;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(platformAccountProvider).value;
    return PlatformCollectionMasthead(
      title: title,
      platform: session?.platform ?? MusicPlatform.kugou,
      platformLabel: session?.platformLabel ?? '本机音乐库',
      showPlatformLabel:
          !hidePlaylistPlatformLabel ||
          session == null ||
          session.platform == MusicPlatform.qishui,
      cover: cover,
      coverBuilder: coverBuilder,
      period: '',
      secondary: showCount ? countLabel ?? '$total 首歌曲' : '',
      actions: actions,
      coverOnly: true,
      onBack: onBack,
      showBackButton: showBackButton,
      search: search,
      showNavigation: showNavigation,
      toolbarActions: toolbarActions,
      detailAction: detailAction,
      description: description,
    );
  }
}
