import '../../shared/widgets/scroll_viewport_edges.dart';
import '../music_platform/music_platform_providers.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/windows/desktop_glass.dart';
import '../../app/windows/windows_playback_bar.dart';
import '../../core/audio/playback_providers.dart';
import '../../core/audio/playback_mode.dart';
import '../../core/platform/windows_desktop.dart';
import '../../core/platform/share_bridge.dart';
import '../../shared/models/track.dart';
import '../../shared/widgets/artwork_image.dart';
import '../../shared/widgets/beta_content_insets.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/liquid_glass_sheet.dart';
import '../../shared/widgets/music_glass_inputs.dart';
import '../../shared/widgets/music_notice.dart';
import '../lyrics/lyric_timing.dart';
import '../experience/presentation/immersive_lyrics.dart';
import '../experience/presentation/desktop_player_toolbar.dart';
import '../experience/presentation/fullscreen_lyrics_stage.dart';
import '../experience/presentation/player_more_menu.dart';
import '../lyrics/presentation/lyric_timing_tools.dart';
import '../lyrics/visuals/lyric_stage_options.dart';
import '../downloads/audio_downloads_page.dart';
import '../player/presentation/now_playing_route.dart';
import '../player/sharing/song_share_sheet.dart';
import '../player/presentation/open_now_playing.dart';
import '../playlists/presentation/add_to_playlist_sheet.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/presentation/kugou_social_failure.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/presentation/kugou_official_page.dart';
import '../music_platform/presentation/kugou_message_history_widgets.dart'
    show kugouConversationTime;
import '../music_platform/presentation/kugou_social_pages.dart';
import '../music_platform/presentation/together_invitation_card.dart';
import '../music_platform/platform_profile_provider.dart';
import '../music_platform/presentation/platform_avatar.dart';
import '../music_platform/presentation/kugou_chat_composer.dart';
import '../music_platform/presentation/kugou_chat_message_body.dart';
import '../music_platform/presentation/music_effects_page.dart';
import '../music_platform/presentation/platform_quality_button.dart';
import '../music_platform/presentation/kugou_song_artist_follow.dart';
import '../music_platform/presentation/platform_design.dart';
import '../music_platform/netease/together/netease_together_controller.dart';
import '../themes/music_application_theme.dart';
import 'kugou_friend_listen_controller.dart';
import 'kugou_friend_invite_actions.dart';
import 'kugou_concept_pair_repository.dart';
import 'kugou_friend_listen_repository.dart';
import 'kugou_friend_listen_report.dart';
import 'kugou_friend_session_state.dart';
import 'kugou_friend_queue_sheet.dart';
import 'kugou_friend_room_motion.dart';
import 'kugou_friend_room_stage.dart';
import 'kugou_room_invitation_view.dart';
import 'kugou_friend_room_visuals.dart';
import 'kugou_friend_lyric_particles.dart';
import '../library/presentation/favorite_toggle_button.dart';
import '../music_platform/presentation/platform_comments_page.dart';
import 'together_page.dart';

enum _EntryChoice { invite, invitations, history, publicRoom }

final _roomPageRoutes = Expando<Route<void>>('kugou-friend-room-page');

/// Open the room above the current page with the desktop player's caption.
void openKugouFriendRoom(BuildContext context, PlatformSession owner) {
  final page = KugouFriendListenPage(owner);
  if (!isWindowsDesktop) {
    openKugouSocialPage(context, page);
    return;
  }
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_roomPageRoutes[navigator]?.isCurrent == true) return;
  final route = NowPlayingTransitionPage(child: page).createRoute(context);
  _roomPageRoutes[navigator] = route;
  unawaited(
    navigator.push(route).whenComplete(() {
      if (identical(_roomPageRoutes[navigator], route)) {
        _roomPageRoutes[navigator] = null;
      }
    }),
  );
}

Future<bool> joinKugouFriendInvitation(
  BuildContext context,
  WidgetRef ref,
  PlatformSession owner,
  KugouFriendInvitation invitation,
) async {
  if (!kugouSocialOwnerIsCurrent(ref, owner)) return false;
  final controller = ref.read(kugouFriendListenControllerProvider);
  if (controller == null || controller.busy) return false;
  final joined = await controller.join(invitation);
  if (!context.mounted || !kugouSocialOwnerIsCurrent(ref, owner)) return false;
  if (joined && controller.room?.id == invitation.roomId) {
    // The standard player already reacts to membership. Reuse its route
    // lease so an invitation cannot stack a second full-screen player.
    unawaited(openNowPlaying(context, ref));
    return true;
  }
  if (controller.error.isNotEmpty) {
    await showKugouSocialFailure(
      context,
      title: '暂时无法加入一起听',
      message: controller.error,
    );
  }
  return false;
}

/// Profile and search invitations share the current playback/session owner.
Future<void> inviteKugouListener(
  BuildContext context,
  WidgetRef ref,
  KugouContact user,
) async {
  final controller = ref.read(kugouFriendListenControllerProvider);
  final track = controller?.playback.current;
  if (controller == null || track == null) {
    showMusicNotice(
      context,
      icon: CupertinoIcons.music_note,
      title: '请先播放一首酷狗歌曲',
      message: '',
    );
    return;
  }
  final ok = await controller.invite(track, user);
  if (!context.mounted) return;
  if (ok) {
    openKugouFriendRoom(context, controller.repository.owner);
  } else {
    await showKugouSocialFailure(
      context,
      title: '邀请未确认',
      message: controller.error,
    );
  }
}

Future<void> showKugouFriendListenPanel(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final controller = ref.read(kugouFriendListenControllerProvider);
  if (controller == null) {
    showMusicNotice(
      context,
      icon: CupertinoIcons.person_2,
      title: '请先登录酷狗',
      message: '',
    );
    return;
  }
  if (ref.read(neteaseTogetherControllerProvider)?.active == true) {
    showMusicNotice(
      context,
      icon: CupertinoIcons.person_2,
      title: '请先退出网易云一起听',
      message: '',
    );
    return;
  }
  final owner = controller.repository.owner;
  // This action is inside NowPlayingPage. That route already switches
  // to the room on activation, so it must keep its original back stack.
  if (controller.room != null) return;
  final appContext = Navigator.of(context, rootNavigator: true).context;
  final action = await showLiquidGlassBottomSheet<_EntryChoice>(
    context: appContext,
    themeBuilder: MusicApplicationTheme.of,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => _ListenEntry(owner),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case _EntryChoice.invitations:
      openKugouSocialPage(context, KugouFriendListenInvitesPage(owner));
    case _EntryChoice.history:
      openKugouSocialPage(context, KugouFriendListenHistoryPage(owner));
    case _EntryChoice.publicRoom:
      openKugouSocialPage(context, const TogetherPage());
    case _EntryChoice.invite:
      await _showInvite(context, controller, track);
  }
}

class _ListenEntry extends StatelessWidget {
  const _ListenEntry(this.owner);
  final PlatformSession owner;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Spacer(),
              const Text(
                '一起听',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () =>
                        Navigator.pop(context, _EntryChoice.history),
                    child: const Text('历史'),
                  ),
                ),
              ),
            ],
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('双人模式'),
                  const SizedBox(height: 18),
                  _PairBanner(owner: owner, atmosphere: 1),
                  const SizedBox(height: 16),
                  Center(
                    child: BetaGlassButton(
                      blue: true,
                      label: '邀请好友',
                      child: const Text('邀请好友'),
                      onPressed: () =>
                          Navigator.pop(context, _EntryChoice.invite),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ListTile(
            leading: const Icon(CupertinoIcons.envelope),
            title: const Text('收到的邀请'),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
            onTap: () => Navigator.pop(context, _EntryChoice.invitations),
          ),
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            tileColor: scheme.surfaceContainerLow,
            leading: const Icon(CupertinoIcons.person_3),
            title: const Text('发起多人模式'),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
            onTap: () => Navigator.pop(context, _EntryChoice.publicRoom),
          ),
        ],
      ),
    );
  }
}

Future<void> _showInvite(
  BuildContext context,
  KugouFriendListenController controller,
  Track track,
) {
  Object? active;
  String? actionError;
  int? contactCount;
  return showLiquidGlassBottomSheet<void>(
    context: context,
    themeBuilder: MusicApplicationTheme.of,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheetState) {
        Future<void> run(Object action, Future<String?> Function() work) async {
          if (active != null || controller.busy) return;
          setSheetState(() {
            active = action;
            actionError = null;
          });
          try {
            final error = await work();
            if (context.mounted) setSheetState(() => actionError = error);
          } finally {
            if (context.mounted) setSheetState(() => active = null);
          }
        }

        return SizedBox(
          height: MediaQuery.sizeOf(context).height * .6,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '邀请跟听',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                // Cold-start membership checks have their own lifecycle. A
                // failure there does not mean this list or its history failed.
                if (actionError case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(error, textAlign: TextAlign.center),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: KugouFriendInviteActions(
                    active: active is KugouInviteShareTarget
                        ? active as KugouInviteShareTarget
                        : null,
                    onSelect: active != null || controller.busy
                        ? null
                        : (mode) => unawaited(
                            run(
                              mode,
                              () => _shareInvite(
                                context,
                                controller,
                                track,
                                mode,
                              ),
                            ),
                          ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 3),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      contactCount == null
                          ? '邀请TA来一起听'
                          : '邀请TA来一起听（$contactCount）',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                Expanded(
                  child: KugouContactList(
                    owner: controller.repository.owner,
                    group: KugouContacts.invitations,
                    actionLabel: '邀请',
                    onCount: (count) {
                      if (context.mounted && count != contactCount) {
                        setSheetState(() => contactCount = count);
                      }
                    },
                    loadingActionId: active is String ? active as String : null,
                    onAction: active != null || controller.busy
                        ? null
                        : (user) => run(user.id, () async {
                            final ok = await controller.invite(track, user);
                            if (!ok) return _inviteOperationError(controller);
                            if (context.mounted) Navigator.pop(context);
                            return null;
                          }),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

String _inviteOperationError(KugouFriendListenController controller) =>
    controller.error.isEmpty ? '邀请暂时无法发起，请重试' : controller.error;

Future<String?> _shareInvite(
  BuildContext context,
  KugouFriendListenController controller,
  Track track,
  KugouInviteShareTarget mode,
) async {
  final url = await controller.share(track);
  if (url == null) return _inviteOperationError(controller);
  if (!context.mounted) return null;
  try {
    switch (mode) {
      case KugouInviteShareTarget.wechat:
        await ShareBridge.shareToWeChat(url.toString());
      case KugouInviteShareTarget.qq:
        await ShareBridge.shareToQQ(url.toString());
      case KugouInviteShareTarget.timeline:
        // Android's package share can expose different destinations across
        // WeChat versions. Keep the invitation ready for a manual Moments
        // post and describe only the launch that this bridge can confirm.
        await Clipboard.setData(ClipboardData(text: url.toString()));
        await ShareBridge.shareToWeChatTimeline(url.toString());
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.share,
            title: '通过微信分享',
            message: '邀请链接已复制，请在微信中选择发送位置，也可粘贴到朋友圈。',
            solidSurface: true,
          );
        }
      case KugouInviteShareTarget.copy:
        await Clipboard.setData(ClipboardData(text: url.toString()));
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.link,
            title: '邀请链接已复制',
            message: '',
            solidSurface: true,
          );
        }
    }
  } on PlatformException catch (error) {
    if (error.code == 'share_target_unavailable') {
      return error.message ?? '请先安装对应应用';
    }
    return '暂时无法打开分享，请重试';
  } on Object {
    return '暂时无法打开分享，请重试';
  }
  return null;
}

class _PairBanner extends ConsumerWidget {
  const _PairBanner({
    required this.owner,
    required this.atmosphere,
    this.avatarSize = 44,
    this.partner,
    this.waiting = false,
    this.onAvatar,
    this.onInvite,
  });
  final PlatformSession owner;
  final KugouContact? partner;
  final bool waiting;
  final int atmosphere;
  final double avatarSize;
  final VoidCallback? onAvatar, onInvite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selfAvatar = ref.watch(platformAccountAvatarProvider(owner.ownerId));
    // The default joined room shares the earbud silhouette with invitations.
    // Explicitly selected atmosphere artwork still renders on its own stage.
    if (waiting || (partner != null && atmosphere == 1)) {
      return KugouWaitingPair(
        waiting: waiting,
        selfAvatar: selfAvatar,
        friendAvatar: partner?.avatar ?? '',
        avatarSize: avatarSize,
        onFriend: onAvatar,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final background = 'assets/images/kugou-together/bg_$atmosphere.png';
    final foreground = 'assets/images/kugou-together/fg_$atmosphere.png';
    return Center(
      child: SizedBox(
        // The shipped backdrop is 840x270 (280x90 at its 3x density), while
        // the foreground is 240x180 (80x60). Scaling both into one rectangle
        // enlarges the foreground and flattens the stage beneath the avatars.
        width: 280,
        height: 90,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: Image.asset(background, fit: BoxFit.contain),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlatformAvatar(url: selfAvatar, size: avatarSize),
                const SizedBox(width: 52),
                if (partner case final user?)
                  GestureDetector(
                    onTap: onAvatar,
                    child: PlatformAvatar(url: user.avatar, size: avatarSize),
                  )
                else
                  IconButton.filledTonal(
                    tooltip: '邀请好友',
                    onPressed: onInvite,
                    style: IconButton.styleFrom(
                      backgroundColor: scheme.surfaceContainerHighest,
                    ),
                    icon: const Icon(CupertinoIcons.add),
                  ),
              ],
            ),
            IgnorePointer(
              child: Image.asset(
                foreground,
                width: 80,
                height: 60,
                fit: BoxFit.contain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class KugouFriendListenPage extends ConsumerStatefulWidget {
  const KugouFriendListenPage(this.owner, {super.key});
  final PlatformSession owner;

  @override
  ConsumerState<KugouFriendListenPage> createState() =>
      _KugouFriendListenPageState();
}

class _KugouFriendListenPageState extends ConsumerState<KugouFriendListenPage> {
  final _motion = KugouRoomMotion();
  bool _chatOpen = false;
  String? _chatRoomEvent;
  bool _showAtmosphere = false;
  bool _desktopLyricsVisible = true;
  bool _confirmingEnd = false;
  int _seenPresenceRevision = 0;

  void _collapse() {
    FocusManager.instance.primaryFocus?.unfocus();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/music/recommend');
    }
  }

  /// The root player route is drawn underneath native window controls. Its
  /// recovery/ended states need the same caption-aware toolbar as a live room;
  /// a normal content-page back button would start at the traffic lights.
  Widget _inactiveRoom(Widget child) {
    if (!isWindowsDesktop) {
      return PlatformPageFrame(title: '一起听', musicChrome: false, child: child);
    }
    return KugouFriendRoomFrame(
      background: const ColoredBox(color: Color(0xff13161d)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: LayoutBuilder(
          builder: (context, bounds) => Column(
            children: [
              _desktopHeader(context, wide: bounds.maxWidth >= 760),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  void _presentPresence(KugouFriendListenController controller) {
    if (_seenPresenceRevision == controller.peerPresenceRevision) return;
    _seenPresenceRevision = controller.peerPresenceRevision;
    if (!controller.peerOffline) return;
    final revision = _seenPresenceRevision;
    // Roster notifications can arrive during build. Present once, after the
    // frame, and discard the event if the friend has already reconnected.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !controller.peerOffline ||
          controller.room == null ||
          controller.peerPresenceRevision != revision) {
        return;
      }
      showMusicNotice(
        context,
        icon: CupertinoIcons.person_crop_circle_badge_xmark,
        title: '好友暂时离线',
        message: '对方重新加入后可以继续一起听',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(kugouFriendListenControllerProvider);
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    if (!current || controller == null) {
      _motion.dismissAfterFrame();
      return _inactiveRoom(const Center(child: Text('酷狗账号已变化')));
    }
    final track = ref.watch(currentTrackProvider);
    final displayOwner =
        ref.watch(platformAccountProvider).value ?? widget.owner;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        _presentPresence(controller);
        final partner = controller.peer;
        final host = controller.room?.ownerId == widget.owner.userId;
        if (_chatOpen && _chatRoomEvent != controller.room?.eventId) {
          _motion.dismissAfterFrame();
        }
        if (controller.room == null) {
          return _inactiveRoom(
            Center(
              child: TextButton(
                onPressed: () => openKugouSocialPage(
                  context,
                  KugouFriendListenHistoryPage(widget.owner),
                ),
                child: const Text('查看一起听历史'),
              ),
            ),
          );
        }
        return KugouRoomVisuals(
          uri: track.coverAsset,
          builder: (context, artwork) => KugouFriendRoomFrame(
            background: KugouRoomBackground(artwork: artwork),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final desktop =
                    isWindowsDesktop &&
                    KugouFriendRoomStage.fitsDesktop(constraints);
                return KugouFriendRoomStage(
                  motion: _motion,
                  header: isWindowsDesktop
                      ? _desktopHeader(
                          context,
                          wide: constraints.maxWidth >= 760,
                          menu: desktop
                              ? null
                              : _roomMenu(context, controller, track),
                        )
                      : Row(
                          children: [
                            BetaGlassBackButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            const Expanded(
                              child: Center(
                                child: Text(
                                  '一起听',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                            _roomMenu(context, controller, track),
                          ],
                        ),
                  members: _PairBanner(
                    owner: displayOwner,
                    avatarSize: desktop && constraints.maxHeight >= 830
                        ? 64
                        : 44,
                    partner: partner ?? controller.pendingInvite,
                    waiting:
                        partner == null && controller.pendingInvite != null,
                    atmosphere: controller.atmosphere,
                    onAvatar: partner == null
                        ? host
                              ? () => _showInvite(context, controller, track)
                              : null
                        : () => openKugouSocialPage(
                            context,
                            KugouUserProfilePage(widget.owner, partner),
                          ),
                    onInvite: host
                        ? () => _showInvite(context, controller, track)
                        : null,
                  ),
                  status: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        controller.togetherTime != null &&
                                (partner != null || controller.peerOffline)
                            ? '你们一起听了${formatKugouTogetherTime(controller.togetherTime!)}'
                            : controller.peerOffline
                            ? '好友已离线，等待重新加入'
                            : partner != null
                            ? '正在同步一起听时长'
                            : controller.pendingRecipient.isEmpty
                            ? '邀请好友加入'
                            : controller.invitationConfirmed
                            ? '已邀请，等待好友加入'
                            : '等待好友加入 · 邀请送达待确认',
                        textAlign: TextAlign.center,
                      ),
                      if (controller.peerOffline &&
                          controller.togetherTime != null)
                        const Text('好友已离线，等待重新加入', textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          KugouRoomAction(
                            key: const ValueKey('kugou-room-chat-entry'),
                            onPressed: partner == null
                                ? null
                                : () => _chat(controller),
                            icon: controller.unreadChatCount > 0
                                ? PlatformAvatar(
                                    url: partner?.avatar ?? '',
                                    size: 20,
                                  )
                                : const Icon(CupertinoIcons.ellipses_bubble),
                            label: controller.unreadChatCount > 0
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('${controller.unreadChatCount}条未读'),
                                      const SizedBox(width: 6),
                                      const DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: Color(0xffff5268),
                                          shape: BoxShape.circle,
                                        ),
                                        child: SizedBox.square(dimension: 6),
                                      ),
                                    ],
                                  )
                                : const Text('聊天'),
                          ),
                          KugouRoomAction(
                            onPressed: () => setState(
                              () => _showAtmosphere = !_showAtmosphere,
                            ),
                            icon: const Icon(CupertinoIcons.star),
                            label: const Text('氛围'),
                          ),
                        ],
                      ),
                      if (controller.roomPlaybackNotice.isNotEmpty)
                        Text(
                          controller.roomPlaybackNotice,
                          textAlign: TextAlign.center,
                        ),
                      if (controller.error.isNotEmpty)
                        Text(controller.error, textAlign: TextAlign.center),
                    ],
                  ),
                  artwork: _showAtmosphere
                      ? _Atmospheres(controller: controller)
                      : _AlbumRecord(
                          key: const ValueKey('kugou-room-artwork'),
                          track: track,
                          artwork: artwork,
                          motion: _motion,
                        ),
                  lyrics: const _FriendLyrics(),
                  desktopLyrics: desktop
                      ? Offstage(
                          offstage: !_desktopLyricsVisible,
                          child: const ImmersiveLyrics(
                            key: ValueKey('kugou-room-desktop-lyrics'),
                            referenceDesign: true,
                            desktopEditorial: true,
                            blurInactiveLines: false,
                            landscape: true,
                          ),
                        )
                      : null,
                  desktopActions: desktop ? _desktopActions(controller) : null,
                  song: desktop
                      ? Row(
                          children: [
                            Expanded(
                              child: _SongInformation(
                                track: track,
                                allowFollow: true,
                                desktop: true,
                              ),
                            ),
                            FavoriteToggleButton(
                              track: track,
                              desktopPlayer: true,
                              desktopInk: Colors.white,
                              compact: true,
                            ),
                            _roomMenu(context, controller, track),
                          ],
                        )
                      : _SongInformation(track: track, allowFollow: true),
                  compactSong: _SongInformation(track: track),
                  playbackDock: _playbackDock(
                    controller,
                    track,
                    desktop: desktop,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _desktopHeader(
    BuildContext context, {
    required bool wide,
    Widget? menu,
  }) => DesktopPlayerToolbar(
    ink: Colors.white,
    wide: wide,
    room: true,
    onBack: _collapse,
    onFullscreenLyrics: () => openFullscreenLyricsRoute(context),
    roomMenu: menu,
  );

  /// Share the desktop player's menu style while routing queue and transport
  /// actions through the active KuGou room.
  Widget _roomMenu(
    BuildContext context,
    KugouFriendListenController controller,
    Track track,
  ) => PlayerMoreMenu(
    key: const ValueKey('kugou-room-menu'),
    track: track,
    foreground: Colors.white,
    dismissImmediatelyOnSelection: (action) => action == 'fullscreen-lyrics',
    groups: [
      const [
        PlayerMenuAction(
          'fullscreen-lyrics',
          '全屏歌词',
          Icons.open_in_full_rounded,
        ),
        PlayerMenuAction('lyric-visuals', '歌词特效', Icons.auto_awesome_outlined),
      ],
      [
        const PlayerMenuAction(
          'queue',
          '待播列表与播放模式',
          CupertinoIcons.list_bullet,
        ),
        const PlayerMenuAction('effects', '音效', CupertinoIcons.waveform),
        const PlayerMenuAction('lyric-timing', '歌词时间调整', CupertinoIcons.time),
        const PlayerMenuAction('comments', '歌曲评论', Icons.chat_bubble_outline),
        const PlayerMenuAction('share', '分享歌曲', CupertinoIcons.square_arrow_up),
        if (track.isRemote)
          const PlayerMenuAction(
            'download',
            '下载音乐',
            CupertinoIcons.arrow_down_circle,
          ),
        const PlayerMenuAction(
          'playlist',
          '添加到歌单',
          CupertinoIcons.music_note_list,
        ),
      ],
      const [
        PlayerMenuAction('leave', '退出一起听', CupertinoIcons.square_arrow_right),
      ],
    ],
    onSelected: (action) async {
      if (!context.mounted || controller.room == null) return;
      switch (action) {
        case 'fullscreen-lyrics':
          await openFullscreenLyricsRoute(context);
        case 'lyric-visuals':
          await showLyricVisualOptions(context, ref);
        case 'queue':
          await showKugouFriendQueueSheet(context, controller);
        case 'effects':
          _openRoomEffects(context);
        case 'lyric-timing':
          await showLyricTimingSheet(context);
        case 'comments':
          await openPlatformSongComments(context, ref, track, fromPlayer: true);
        case 'share':
          await showSongShareSheet(context, track);
        case 'download':
          await enqueueAudioDownload(context, ref, track);
        case 'playlist':
          await showAddToPlaylistSheet(context, ref, track);
        case 'leave':
          await _end(controller);
      }
    },
  );

  void _openRoomEffects(BuildContext context) => openKugouSocialPage(
    context,
    const MusicEffectsPage(localCatalogOnly: true),
  );

  Widget _desktopActions(KugouFriendListenController controller) {
    final lyricsVisible = _desktopLyricsVisible;
    return DesktopGlass.playerControl(
      radius: 24,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '歌词',
              isSelected: lyricsVisible,
              onPressed: () =>
                  setState(() => _desktopLyricsVisible = !lyricsVisible),
              selectedIcon: const Icon(
                CupertinoIcons.quote_bubble_fill,
                size: 22,
              ),
              icon: const Icon(CupertinoIcons.quote_bubble, size: 22),
              style: IconButton.styleFrom(
                backgroundColor: lyricsVisible
                    ? const Color(0x22FFFFFF)
                    : Colors.transparent,
                foregroundColor: lyricsVisible
                    ? const Color(0xff62abff)
                    : Colors.white,
              ),
            ),
            IconButton(
              key: const ValueKey('kugou-room-queue'),
              tooltip: '一起听播放列表',
              onPressed: () => showKugouFriendQueueSheet(context, controller),
              icon: const Icon(CupertinoIcons.list_bullet, size: 22),
              style: IconButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playbackDock(
    KugouFriendListenController controller,
    Track track, {
    required bool desktop,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: desktop
              ? WrapAlignment.center
              : WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (desktop)
                  const PlatformQualityButton(
                    desktopPill: true,
                    ink: Colors.white,
                  )
                else ...[
                  const PlatformQualityButton(compact: true),
                  TextButton(
                    key: const ValueKey('kugou-room-effects'),
                    onPressed: () => _openRoomEffects(context),
                    child: const Text('音效'),
                  ),
                ],
              ],
            ),
            if (!desktop)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FavoriteToggleButton(track: track, player: true),
                  IconButton(
                    key: const ValueKey('kugou-room-song-comments'),
                    tooltip: '歌曲评论',
                    onPressed: () => openPlatformSongComments(
                      context,
                      ref,
                      track,
                      fromPlayer: true,
                    ),
                    icon: const Icon(CupertinoIcons.chat_bubble_text),
                  ),
                  IconButton(
                    key: const ValueKey('kugou-room-queue'),
                    tooltip: '一起听播放列表',
                    onPressed: () =>
                        showKugouFriendQueueSheet(context, controller),
                    icon: const Icon(CupertinoIcons.list_bullet),
                  ),
                ],
              ),
          ],
        ),
        _FriendPlaybackControls(
          key: const ValueKey('kugou-room-playback-controls'),
          controller: controller,
          track: track,
          desktop: desktop,
          // The native room accepts manual transport from either
          // participant; natural completion remains owner-driven.
          canControl: true,
        ),
      ],
    ),
  );

  Future<void> _end(KugouFriendListenController controller) async {
    final current = controller.room;
    if (current == null || _confirmingEnd || controller.busy) return;
    final reportable = controller.hasJoinedPeer;
    setState(() => _confirmingEnd = true);
    bool? confirmed;
    try {
      confirmed = await showKugouRoomExitDialog(
        context,
        reportable: reportable,
      );
    } finally {
      if (mounted) setState(() => _confirmingEnd = false);
    }
    // A delayed answer belongs only to the session shown by this dialog.
    // Cancellation never writes to the service; a replaced room stays intact.
    if (!mounted ||
        confirmed != true ||
        controller.room?.id != current.id ||
        controller.room?.eventId != current.eventId) {
      return;
    }
    final peer = controller.reportPeer;
    final ended = await controller.leave();
    if (!mounted || ended == null) return;
    if (ended.peerId.isEmpty) {
      await Navigator.of(context).maybePop();
      return;
    }
    openKugouSocialPage(
      context,
      KugouFriendListenReport(
        owner: widget.owner,
        peerId: ended.peerId,
        roomId: ended.roomId,
        conceptPeer: KugouConceptPairRepository.owns(current) && peer != null
            ? peer
            : null,
      ),
    );
  }

  Future<void> _chat(KugouFriendListenController controller) async {
    if (_chatOpen) return;
    setState(() {
      _chatOpen = true;
      _chatRoomEvent = controller.room?.eventId;
      _showAtmosphere = false;
    });
    controller.setChatVisible(true);
    try {
      await showKugouRoomChat(
        context: context,
        motion: _motion,
        builder: (context) => _RoomChat(controller),
      );
    } finally {
      controller.setChatVisible(false);
      if (mounted) {
        setState(() {
          _chatOpen = false;
          _chatRoomEvent = null;
        });
      }
    }
  }
}

class _SongInformation extends StatelessWidget {
  const _SongInformation({
    required this.track,
    this.allowFollow = false,
    this.desktop = false,
  });
  final Track track;
  final bool allowFollow, desktop;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        track.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: desktop ? Colors.white : null,
          fontSize: desktop ? 24 : null,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 4),
      if (allowFollow && track.source == TrackSource.kugou)
        KugouSongArtistFollow(
          track: track,
          artistStyle: desktop
              ? const TextStyle(color: Color(0xbbffffff), fontSize: 15)
              : null,
        )
      else
        Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
    ],
  );
}

/// The original cover and record stay mounted while chat changes their paint
/// position. Only the sleeve fades, revealing the same colored disc behind it.
class _AlbumRecord extends StatelessWidget {
  const _AlbumRecord({
    required this.track,
    required this.artwork,
    required this.motion,
    super.key,
  });
  final Track track;
  final KugouRoomArtwork artwork;
  final KugouRoomMotion motion;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = constraints.maxHeight;
      return Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            right: 0,
            child: KugouSpinningDisc(
              child: Container(
                width: side * .9,
                height: side * .9,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: artwork.discColors),
                ),
                child: ClipOval(
                  child: ArtworkImage(
                    uri: track.coverAsset,
                    width: side * .54,
                    height: side * .54,
                    decodeWidth: 256,
                    decodeHeight: 256,
                    persistentNetworkCacheKey: 'public-artwork-v1',
                    frameOwner: track.id,
                  ),
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: motion,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ArtworkImage(
                uri: track.coverAsset,
                width: side,
                height: side,
                decodeWidth: 256,
                decodeHeight: 256,
                persistentNetworkCacheKey: 'public-artwork-v1',
                frameOwner: track.id,
              ),
            ),
            builder: (context, child) =>
                Opacity(opacity: 1 - motion.value, child: child),
          ),
        ],
      );
    },
  );
}

class _Atmospheres extends StatelessWidget {
  const _Atmospheres({required this.controller});
  final KugouFriendListenController controller;
  static const _titles = ['听友空间', '夏日沙滩', '快乐露营', '表白时刻'];

  @override
  Widget build(BuildContext context) => GridView.builder(
    physics: const NeverScrollableScrollPhysics(),
    shrinkWrap: true,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.5,
    ),
    itemCount: _titles.length,
    itemBuilder: (context, index) {
      final id = index + 1;
      final selected = id == controller.atmosphere;
      final scheme = Theme.of(context).colorScheme;
      return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: selected
                ? BorderSide(color: scheme.primary, width: 1.5)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: selected || controller.busy
                ? null
                : () => controller.changeAtmosphere(id),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(
                    child: Image.asset(
                      'assets/images/kugou-together/preview_$id.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                  Text(
                    _titles[index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The two lyric lines follow the shared timed document. Position updates
/// rebuild only this small subtree, without rebuilding the artwork or room.
final _friendSeekTimeProvider = StreamProvider.autoDispose<DateTime>((ref) {
  return ref
      .watch(audioHandlerProvider)
      .seekingStream
      .where((seeking) => seeking)
      .map((_) => DateTime.now());
});

class _FriendLyrics extends ConsumerWidget {
  const _FriendLyrics();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final document = ref.watch(currentTimedLyricsProvider).value;
    if (document?.isInstrumentalNotice ?? false) {
      return Center(
        child: Text(
          document!.lines.single.text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      );
    }
    if (document == null || !document.isSynced || document.lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final index = document
        .activeIndexAt(position)
        .clamp(0, document.lines.length - 1);
    final scheme = Theme.of(context).colorScheme;
    final lastSeek = ref.watch(_friendSeekTimeProvider).value;
    final seeking =
        ref.read(audioHandlerProvider).isSeeking ||
        lastSeek != null &&
            DateTime.now().difference(lastSeek) < const Duration(seconds: 1);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KugouFriendLyricLine(
            trackId: ref.watch(
              currentTrackProvider.select((track) => track.id),
            ),
            index: index,
            position: position,
            playing: ref.watch(playbackStateProvider).value?.playing ?? false,
            seeking: seeking,
            text: document.lines[index].text,
            style:
                (Theme.of(context).textTheme.titleLarge ??
                        const TextStyle(fontSize: 22))
                    .copyWith(fontWeight: FontWeight.w600),
          ),
          if (index + 1 < document.lines.length)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                document.lines[index + 1].text,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _FriendPlaybackControls extends ConsumerStatefulWidget {
  const _FriendPlaybackControls({
    required this.controller,
    required this.track,
    required this.canControl,
    required this.desktop,
    super.key,
  });
  final KugouFriendListenController controller;
  final Track track;
  final bool canControl;
  final bool desktop;

  @override
  ConsumerState<_FriendPlaybackControls> createState() =>
      _FriendPlaybackControlsState();
}

class _FriendPlaybackControlsState
    extends ConsumerState<_FriendPlaybackControls> {
  double? _dragValue;

  static String _time(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final track = widget.track;
    final canControl = widget.canControl;
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final maximum = track.duration.inMilliseconds
        .clamp(1, 864000000)
        .toDouble();
    final label = Theme.of(context).textTheme.labelSmall;
    final elapsedLabel = Text(_time(position), style: label);
    final remaining = track.duration - position;
    final durationLabel = Text(
      widget.desktop
          ? '−${_time(remaining.isNegative ? Duration.zero : remaining)}'
          : _time(track.duration),
      style: label,
    );
    final fraction = (_dragValue ?? position.inMilliseconds)
        .clamp(0, maximum)
        .toDouble();
    void previewSeek(double value) => setState(() => _dragValue = value);
    Future<void> requestSeek(double value) async {
      if (!controller.busy) {
        await controller.seek(Duration(milliseconds: value.round()));
      }
      if (mounted) setState(() => _dragValue = null);
    }

    final progress = IgnorePointer(
      ignoring: controller.busy,
      child: widget.desktop
          ? DesktopLineSlider(
              ink: Colors.white,
              smallThumb: true,
              dragging: _dragValue != null,
              child: Slider(
                value: fraction,
                max: maximum,
                onChanged: canControl ? previewSeek : null,
                onChangeEnd: canControl ? requestSeek : null,
              ),
            )
          : MusicSlider(
              value: fraction,
              max: maximum,
              onChanged: canControl ? previewSeek : null,
              onChangeEnd: canControl ? requestSeek : null,
            ),
    );
    if (widget.desktop) {
      final mode = controller.roomPlaybackMode;
      final canChange = canControl && !controller.busy;
      final canSkip = canChange && controller.peer != null;
      final nextRepeat = switch (mode) {
        PlaybackMode.sequential || PlaybackMode.random =>
          controller.availableRoomModes.contains(PlaybackMode.list)
              ? PlaybackMode.list
              : PlaybackMode.single,
        PlaybackMode.list => PlaybackMode.single,
        PlaybackMode.single => PlaybackMode.sequential,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 25, child: progress),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [elapsedLabel, durationLabel],
          ),
          const SizedBox(height: 8),
          WindowsTransport(
            ink: Colors.white,
            accent: const Color(0xff83baff),
            large: true,
            room: (
              mode: mode,
              previous: canSkip ? () => controller.next(forward: false) : null,
              toggle: canChange
                  ? () => controller.playback.setPlaying(!playing)
                  : null,
              next: canSkip ? () => controller.next() : null,
              shuffle: canChange
                  ? () => controller.setRoomMode(
                      mode == PlaybackMode.random
                          ? PlaybackMode.sequential
                          : PlaybackMode.random,
                    )
                  : null,
              repeat: canChange
                  ? () => controller.setRoomMode(nextRepeat)
                  : null,
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        Row(
          children: [
            elapsedLabel,
            Expanded(child: progress),
            durationLabel,
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              key: const ValueKey('kugou-room-previous'),
              constraints: const BoxConstraints.tightFor(width: 52, height: 52),
              tooltip: '上一首',
              onPressed:
                  canControl && controller.peer != null && !controller.busy
                  ? () => controller.next(forward: false)
                  : null,
              icon: const Icon(CupertinoIcons.backward_end_fill),
            ),
            IconButton.filledTonal(
              constraints: const BoxConstraints.tightFor(width: 52, height: 52),
              tooltip: playing ? '暂停' : '播放',
              onPressed: canControl
                  ? () {
                      if (!controller.busy) {
                        controller.playback.setPlaying(!playing);
                      }
                    }
                  : null,
              icon: Icon(
                playing ? CupertinoIcons.pause_solid : CupertinoIcons.play_fill,
              ),
            ),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 52, height: 52),
              tooltip: '下一首',
              onPressed: canControl && controller.peer != null
                  ? () {
                      if (!controller.busy) controller.next();
                    }
                  : null,
              icon: const Icon(CupertinoIcons.forward_end_fill),
            ),
          ],
        ),
      ],
    );
  }
}

/// Capture begins only for the held pointer. Pointer cancellation and removing
/// the control both close the mic while the receive stream remains connected.
class _VoiceTalkButton extends StatefulWidget {
  const _VoiceTalkButton(this.controller);
  final KugouFriendListenController controller;
  @override
  State<_VoiceTalkButton> createState() => _VoiceTalkButtonState();
}

class _VoiceTalkButtonState extends State<_VoiceTalkButton> {
  int? _pointer;
  void _release() {
    _pointer = null;
    unawaited(widget.controller.voice.speak(false));
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '按住说话，松开停止',
    child: Listener(
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        unawaited(widget.controller.voice.speak(true));
      },
      onPointerUp: (event) {
        if (_pointer == event.pointer) _release();
      },
      onPointerCancel: (event) {
        if (_pointer == event.pointer) _release();
      },
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(widget.controller.voice.speaking ? '正在说话，松开停止' : '按住说话'),
      ),
    ),
  );
}

class _RoomChat extends StatefulWidget {
  const _RoomChat(this.controller);
  final KugouFriendListenController controller;

  @override
  State<_RoomChat> createState() => _RoomChatState();
}

class _RoomChatState extends State<_RoomChat> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.controller.setChatVisible(true);
  }

  @override
  void dispose() {
    widget.controller.setChatVisible(false);
    _text.dispose();
    super.dispose();
  }

  Future<bool> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return false;
    _text.clear();
    final ok = await widget.controller.send(text);
    if (!ok && mounted && _text.text.isEmpty) _text.text = text;
    return ok;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final rows = widget.controller.messages.reversed.toList(growable: false);
      final owner = widget.controller.repository.owner;
      final peer = widget.controller.peer;
      final room = widget.controller.room;
      final showVoice = room != null && !KugouConceptPairRepository.owns(room);
      final arrival = widget.controller.latestArrival;
      final hasArrivalMessage =
          arrival != null &&
          rows.any(
            (item) =>
                item.system &&
                item.userId == arrival.id &&
                (item.text.contains('来啦') || item.text.contains('加入')),
          );
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('kugou-room-chat-members'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                    ),
                    child: Row(
                      children: [
                        PlatformAvatar(url: owner.avatarUrl, size: 28),
                        if (peer != null) ...[
                          const SizedBox(width: 4),
                          PlatformAvatar(url: peer.avatar, size: 28),
                        ],
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Text('正在一起听', overflow: TextOverflow.ellipsis),
                        ),
                        const Icon(CupertinoIcons.chevron_right, size: 13),
                      ],
                    ),
                  ),
                ),
                // The chat owns the intercom controls and its feedback. The
                // hold-to-talk widget releases capture when this sheet closes.
                if (showVoice)
                  TextButton.icon(
                    key: const ValueKey('kugou-room-chat-voice'),
                    onPressed:
                        widget.controller.peer == null ||
                            widget.controller.busy ||
                            widget.controller.voice.connecting
                        ? null
                        : widget.controller.voice.connected
                        ? widget.controller.voice.disconnect
                        : widget.controller.connectVoice,
                    icon: widget.controller.voice.connecting
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CupertinoActivityIndicator(),
                          )
                        : Icon(
                            widget.controller.voice.connected
                                ? CupertinoIcons.mic_fill
                                : CupertinoIcons.mic,
                          ),
                    label: Text(
                      widget.controller.voice.connecting
                          ? '语音连接中'
                          : widget.controller.voice.connected
                          ? '关闭对讲'
                          : '语音对讲',
                    ),
                  ),
              ],
            ),
          ),
          if (arrival != null && !hasArrivalMessage)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Chip(
                  key: const ValueKey('kugou-room-chat-arrival'),
                  avatar: PlatformAvatar(url: arrival.avatar, size: 22),
                  label: Text(
                    '${arrival.displayName} 来啦！',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          Expanded(
            child: ScrollViewportEdges(
              child: ListView.builder(
                reverse: true,
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final item = rows[index];
                  final avatar = item.avatar.isNotEmpty
                      ? item.avatar
                      : item.userId == owner.userId
                      ? owner.avatarUrl
                      : peer?.avatar ?? '';
                  if (item.system) {
                    return Align(
                      key: ValueKey(item.id),
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Chip(
                          avatar: PlatformAvatar(url: avatar, size: 22),
                          label: Text(item.text),
                        ),
                      ),
                    );
                  }
                  return ListTile(
                    key: ValueKey(item.id),
                    leading: PlatformAvatar(url: avatar, size: 34),
                    title: Text(item.name),
                    trailing: item.state == KugouRoomTextState.sending
                        ? const Text('发送中')
                        : item.state == KugouRoomTextState.failed
                        ? const Text('未确认发送')
                        : null,
                    subtitle: KugouChatMessageBody(
                      text: item.text,
                      image: item.image,
                    ),
                  );
                },
              ),
            ),
          ),
          if (widget.controller.error.isNotEmpty)
            Text(widget.controller.error, textAlign: TextAlign.center),
          if (widget.controller.chatError.isNotEmpty)
            Text(widget.controller.chatError, textAlign: TextAlign.center),
          if (showVoice && widget.controller.voice.error.isNotEmpty)
            Text(widget.controller.voice.error, textAlign: TextAlign.center),
          if (showVoice && widget.controller.voice.connected)
            _VoiceTalkButton(widget.controller),
          KugouChatComposer(
            controller: _text,
            sending: false,
            onSendConfirmed: _send,
            keyboardVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
            hintText: '我来说说',
            roomStyle: true,
          ),
        ],
      );
    },
  );
}

class KugouFriendListenInvitesPage extends ConsumerStatefulWidget {
  const KugouFriendListenInvitesPage(this.owner, {this.invitation, super.key});
  final PlatformSession owner;
  final KugouFriendInvitation? invitation;

  @override
  ConsumerState<KugouFriendListenInvitesPage> createState() =>
      _KugouFriendListenInvitesState();
}

class _KugouFriendListenInvitesState
    extends ConsumerState<KugouFriendListenInvitesPage> {
  late Future<List<KugouFriendInvitation>> _received = _read();
  List<KugouFriendInvitation>? _cached;
  bool _joining = false;
  final _ended = <(int, String)>{};

  Future<List<KugouFriendInvitation>> _read() async {
    if (widget.invitation case final invite?) return [invite];
    final repository = ref
        .read(kugouFriendListenControllerProvider)
        ?.repository;
    if (repository == null) return const [];
    final cached = await repository.invitations(includeRemote: false);
    if (mounted && cached.isNotEmpty) setState(() => _cached = cached);
    return repository.invitations();
  }

  Future<void> _refresh() async {
    final future = _read();
    setState(() => _received = future);
    try {
      await future;
    } on Object {
      // The page reads the same future and presents its retry state.
    }
  }

  Future<void> _join(KugouFriendInvitation invite) async {
    if (_joining) return;
    final controller = ref.read(kugouFriendListenControllerProvider);
    if (controller == null) return;
    setState(() => _joining = true);
    bool joined;
    try {
      if (await controller.repository.invitationHost(invite) == null) {
        if (mounted) {
          setState(() {
            _ended.add((invite.roomId, invite.eventId));
            _joining = false;
          });
        }
        return;
      }
      joined = await controller.join(invite);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _joining = false);
      showMusicNotice(
        context,
        icon: CupertinoIcons.info_circle,
        title: '无法确认房间状态',
        message: error is KugouOfficialException ? error.message : '请稍后重试',
      );
      return;
    }
    if (!mounted) return;
    setState(() => _joining = false);
    if (joined) {
      openKugouFriendRoom(context, widget.owner);
    } else if (controller.error.isNotEmpty) {
      showMusicNotice(
        context,
        icon: CupertinoIcons.info_circle,
        title: '加入未确认',
        message: controller.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    title: '一起听邀请',
    child: !kugouSocialOwnerIsCurrent(ref, widget.owner)
        ? const Center(child: Text('酷狗账号已变化'))
        : FutureBuilder<List<KugouFriendInvitation>>(
            future: _received,
            builder: (context, snapshot) {
              if (snapshot.hasError && _cached == null) {
                return Center(
                  child: TextButton(
                    onPressed: _refresh,
                    child: const Text('暂时无法读取邀请，点击重试'),
                  ),
                );
              }
              final rows = snapshot.data ?? _cached;
              if (rows == null) {
                return const Center(child: CupertinoActivityIndicator());
              }
              return RefreshIndicator(
                onRefresh: _refresh,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: BetaContentInsets.musicPaddingOf(
                    context,
                    const EdgeInsets.all(12),
                  ),
                  itemCount: rows.isEmpty ? 1 : rows.length,
                  itemBuilder: (context, index) {
                    if (rows.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('暂时没有双人邀请')),
                      );
                    }
                    final invite = rows[index];
                    final ended = _ended.contains((
                      invite.roomId,
                      invite.eventId,
                    ));
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            onTap: () => openKugouSocialPage(
                              context,
                              KugouUserProfilePage(
                                widget.owner,
                                invite.inviter,
                              ),
                            ),
                            leading: PlatformAvatar(
                              url: invite.inviter.avatar,
                              size: 38,
                            ),
                            title: Text(invite.inviter.displayName),
                            subtitle: invite.time > 0
                                ? Text(kugouConversationTime(invite.time))
                                : null,
                            trailing: ended ? const Text('已结束') : null,
                          ),
                          TogetherInvitationCard(
                            title: invite.song,
                            artist: invite.artist,
                            cover: invite.cover,
                            onJoin: _joining || ended
                                ? null
                                : () => _join(invite),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
  );
}

class KugouFriendListenHistoryPage extends ConsumerStatefulWidget {
  const KugouFriendListenHistoryPage(this.owner, {super.key});
  final PlatformSession owner;

  @override
  ConsumerState<KugouFriendListenHistoryPage> createState() =>
      _KugouFriendListenHistoryPageState();
}

class _KugouFriendListenHistoryPageState
    extends ConsumerState<KugouFriendListenHistoryPage> {
  final _records = <KugouFriendListenRecord>[];
  KugouFriendListenRecord? _frequent;
  int _page = 0;
  bool _busy = false, _more = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final repository = KugouFriendListenRepository(
        ref.read(kugouSocialRepositoryProvider).api,
        widget.owner,
      );
      final result = await repository.history(_page + 1);
      if (!mounted) return;
      setState(() {
        _page++;
        if (_page == 1) _frequent = result.frequent;
        _records.addAll(result.recent);
        _more = result.nextPage;
        _error = '';
      });
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = error is KugouOfficialException
              ? error.message
              : '一起听历史暂时无法读取',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _report(KugouFriendListenRecord row, {bool frequent = false}) =>
      openKugouSocialPage(
        context,
        KugouFriendListenReport(
          owner: widget.owner,
          peerId: row.peer.id,
          roomId: frequent ? '' : row.roomId,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    return PlatformPageFrame(
      title: '一起听历史',
      centerTitle: true,
      actions: [
        if (current)
          IconButton(
            tooltip: '记录管理',
            onPressed: () => openKugouOfficialPage(
              context,
              ref,
              widget.owner,
              KugouFriendListenRepository.historyUri,
              title: '一起听历史',
            ),
            icon: const Icon(CupertinoIcons.ellipsis),
          ),
      ],
      child: !current
          ? const Center(child: Text('酷狗账号已变化'))
          : CustomScrollView(
              slivers: [
                if (_frequent case final frequent?)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '最常一起听的人',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ListTile(
                            tileColor: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: PlatformAvatar(
                              url: frequent.peer.avatar,
                              size: 52,
                            ),
                            title: Text(frequent.peer.displayName),
                            trailing: TextButton(
                              onPressed: () =>
                                  _report(frequent, frequent: true),
                              child: const Text('缘分报告'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      '最近记录',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: _records.length,
                  itemBuilder: (context, index) {
                    final row = _records[index];
                    final date = row.meetTime;
                    final previous = index == 0
                        ? null
                        : _records[index - 1].meetTime;
                    final newDay =
                        date != null &&
                        (previous == null ||
                            !DateUtils.isSameDay(date, previous));
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (newDay)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text('${date.month}月${date.day}日'),
                            ),
                          ListTile(
                            tileColor: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: GestureDetector(
                              onTap: () => openKugouSocialPage(
                                context,
                                KugouUserProfilePage(widget.owner, row.peer),
                              ),
                              child: PlatformAvatar(
                                url: row.peer.avatar,
                                size: 46,
                              ),
                            ),
                            title: Text(row.peer.displayName),
                            subtitle: Text(
                              '一起听了${row.seconds ~/ 60}分钟 共${row.songs}首歌',
                            ),
                            onTap: row.roomId.isEmpty
                                ? null
                                : () => _report(row),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: _busy
                        ? const Center(child: CupertinoActivityIndicator())
                        : _error.isNotEmpty
                        ? Center(
                            child: TextButton(
                              onPressed: _load,
                              child: Text('$_error · 重试'),
                            ),
                          )
                        : _more
                        ? Center(
                            child: TextButton(
                              onPressed: _load,
                              child: const Text('加载更多'),
                            ),
                          )
                        : Center(
                            child: Text(
                              _records.isEmpty ? '还没有一起听记录' : '仅展示最近3个月的记录',
                            ),
                          ),
                  ),
                ),
              ],
            ),
    );
  }
}
