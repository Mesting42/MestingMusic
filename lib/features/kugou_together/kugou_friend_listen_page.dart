import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/platform/share_bridge.dart';
import '../../shared/models/track.dart';
import '../../shared/widgets/artwork_image.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/liquid_glass_sheet.dart';
import '../../shared/widgets/music_glass_inputs.dart';
import '../../shared/widgets/music_notice.dart';
import '../lyrics/lyric_timing.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/presentation/kugou_official_page.dart';
import '../music_platform/presentation/kugou_social_pages.dart';
import '../music_platform/presentation/platform_avatar.dart';
import '../music_platform/presentation/platform_comment_composer.dart';
import '../music_platform/presentation/platform_design.dart';
import '../music_platform/netease/together/netease_together_controller.dart';
import '../themes/music_application_theme.dart';
import 'kugou_friend_listen_controller.dart';
import 'kugou_friend_listen_repository.dart';
import 'kugou_friend_listen_report.dart';
import 'together_page.dart';

enum _EntryChoice { invite, invitations, history, publicRoom }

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
  if (controller.room != null) {
    openKugouSocialPage(context, KugouFriendListenPage(owner));
    return;
  }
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
      if (context.mounted && controller.room != null) {
        openKugouSocialPage(context, KugouFriendListenPage(owner));
      }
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
  return showLiquidGlassBottomSheet<void>(
    context: context,
    themeBuilder: MusicApplicationTheme.of,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SizedBox(
      height: MediaQuery.sizeOf(context).height * .6,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => Column(
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '邀请跟听',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
            ),
            if (controller.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(controller.error, textAlign: TextAlign.center),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: controller.busy
                        ? null
                        : () => _shareInvite(
                            context,
                            controller,
                            track,
                            _ShareInvite.wechat,
                          ),
                    icon: const Icon(CupertinoIcons.chat_bubble_2),
                    label: const Text('微信好友'),
                  ),
                  TextButton.icon(
                    onPressed: controller.busy
                        ? null
                        : () => _shareInvite(
                            context,
                            controller,
                            track,
                            _ShareInvite.qq,
                          ),
                    icon: const Icon(CupertinoIcons.person_2),
                    label: const Text('QQ好友'),
                  ),
                  TextButton.icon(
                    onPressed: controller.busy
                        ? null
                        : () => _shareInvite(
                            context,
                            controller,
                            track,
                            _ShareInvite.timeline,
                          ),
                    icon: const Icon(CupertinoIcons.camera),
                    label: const Text('朋友圈'),
                  ),
                  TextButton.icon(
                    onPressed: controller.busy
                        ? null
                        : () => _shareInvite(
                            context,
                            controller,
                            track,
                            _ShareInvite.system,
                          ),
                    icon: const Icon(CupertinoIcons.square_arrow_up),
                    label: const Text('分享链接'),
                  ),
                  TextButton.icon(
                    onPressed: controller.busy
                        ? null
                        : () => _shareInvite(
                            context,
                            controller,
                            track,
                            _ShareInvite.copy,
                          ),
                    icon: const Icon(CupertinoIcons.link),
                    label: const Text('复制链接'),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('邀请TA来一起听'),
              ),
            ),
            if (controller.busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: KugouContactList(
                owner: controller.repository.owner,
                group: KugouContacts.invitations,
                actionLabel: '邀请',
                onAction: controller.busy
                    ? null
                    : (user) async {
                        final ok = await controller.invite(track, user);
                        if (ok && context.mounted) Navigator.pop(context);
                      },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

enum _ShareInvite { wechat, qq, timeline, system, copy }

Future<void> _shareInvite(
  BuildContext context,
  KugouFriendListenController controller,
  Track track,
  _ShareInvite mode,
) async {
  final url = await controller.share(track);
  if (url == null || !context.mounted) return;
  try {
    switch (mode) {
      case _ShareInvite.wechat:
        await ShareBridge.shareToWeChat(url.toString());
      case _ShareInvite.qq:
        await ShareBridge.shareToQQ(url.toString());
      case _ShareInvite.timeline:
        await ShareBridge.shareToWeChatTimeline(url.toString());
      case _ShareInvite.system:
        await ShareBridge.shareText(url.toString(), title: '邀请一起听歌');
      case _ShareInvite.copy:
        await Clipboard.setData(ClipboardData(text: url.toString()));
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.link,
            title: '邀请链接已复制',
            message: '',
          );
        }
    }
  } on Object {
    if (context.mounted) {
      showMusicNotice(
        context,
        icon: CupertinoIcons.info_circle,
        title: '暂时无法打开分享',
        message: '',
      );
    }
  }
}

class _PairBanner extends StatelessWidget {
  const _PairBanner({
    required this.owner,
    required this.atmosphere,
    this.partner,
    this.onAvatar,
    this.onInvite,
  });
  final PlatformSession owner;
  final KugouContact? partner;
  final int atmosphere;
  final VoidCallback? onAvatar, onInvite;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = 'assets/images/kugou-together/bg_$atmosphere.png';
    final foreground = 'assets/images/kugou-together/fg_$atmosphere.png';
    return Center(
      child: SizedBox(
        width: 276,
        height: 76,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: Image.asset(background, fit: BoxFit.contain),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlatformAvatar(url: owner.avatarUrl, size: 50),
                const SizedBox(width: 40),
                if (partner case final user?)
                  GestureDetector(
                    onTap: onAvatar,
                    child: PlatformAvatar(url: user.avatar, size: 50),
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
            Positioned.fill(
              child: IgnorePointer(
                child: Image.asset(foreground, fit: BoxFit.contain),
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
  bool _showAtmosphere = false;

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(kugouFriendListenControllerProvider);
    final current = kugouSocialOwnerIsCurrent(ref, widget.owner);
    if (!current || controller == null) {
      return const PlatformPageFrame(
        title: '一起听',
        child: Center(child: Text('酷狗账号已变化')),
      );
    }
    final track = ref.watch(currentTrackProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final partner = controller.peer;
        final host = controller.room?.ownerId == widget.owner.userId;
        return PlatformPageFrame(
          title: '一起听',
          centerTitle: true,
          musicChrome: false,
          actions: [
            IconButton(
              tooltip: '结束一起听',
              onPressed: controller.busy || controller.room == null
                  ? null
                  : () => _end(controller),
              icon: const Icon(CupertinoIcons.power),
            ),
          ],
          child: controller.room == null
              ? Center(
                  child: TextButton(
                    onPressed: () => openKugouSocialPage(
                      context,
                      KugouFriendListenHistoryPage(widget.owner),
                    ),
                    child: const Text('查看一起听历史'),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    _PairBanner(
                      owner: widget.owner,
                      partner: partner,
                      atmosphere: controller.atmosphere,
                      onAvatar: partner == null
                          ? null
                          : () => openKugouSocialPage(
                              context,
                              KugouUserProfilePage(widget.owner, partner),
                            ),
                      onInvite: host
                          ? () => _showInvite(context, controller, track)
                          : null,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      partner != null
                          ? '和好友共享好歌'
                          : controller.pendingRecipient.isEmpty
                          ? '邀请好友加入'
                          : '等待好友加入',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: partner == null
                              ? null
                              : () => _chat(controller),
                          icon: const Icon(CupertinoIcons.chat_bubble),
                          label: const Text('聊天'),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(
                            () => _showAtmosphere = !_showAtmosphere,
                          ),
                          icon: const Icon(CupertinoIcons.star),
                          label: const Text('氛围'),
                        ),
                      ],
                    ),
                    if (controller.error.isNotEmpty)
                      Text(controller.error, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    if (_showAtmosphere)
                      _Atmospheres(controller: controller)
                    else
                      _AlbumRecord(track: track),
                    if (!_showAtmosphere) const _FriendLyrics(),
                    const SizedBox(height: 28),
                    Text(
                      track.title,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(track.artist),
                    _FriendPlaybackControls(
                      controller: controller,
                      track: track,
                      canControl: host,
                    ),
                  ],
                ),
        );
      },
    );
  }

  Future<void> _end(KugouFriendListenController controller) async {
    final ended = await controller.leave();
    if (!mounted || ended == null) return;
    openKugouSocialPage(
      context,
      KugouFriendListenReport(
        owner: widget.owner,
        peerId: ended.peerId,
        roomId: ended.roomId,
      ),
    );
  }

  Future<void> _chat(KugouFriendListenController controller) =>
      showLiquidGlassBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: _RoomChat(controller),
        ),
      );
}

class _AlbumRecord extends StatelessWidget {
  const _AlbumRecord({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = (constraints.maxWidth * .7).clamp(100.0, 260.0);
        return Center(
          child: SizedBox(
            width: side * 1.34,
            height: side,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  right: 0,
                  child: Container(
                    width: side * .9,
                    height: side * .9,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [Color(0xfff8f8f8), Color(0xffc5d0da)],
                      ),
                    ),
                    child: ClipOval(
                      child: ArtworkImage(
                        uri: track.coverAsset,
                        width: side * .54,
                        height: side * .54,
                      ),
                    ),
                  ),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ArtworkImage(
                    uri: track.coverAsset,
                    width: side,
                    height: side,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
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
class _FriendLyrics extends ConsumerWidget {
  const _FriendLyrics();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final document = ref.watch(currentTimedLyricsProvider).value;
    if (document == null || !document.isSynced || document.lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final index = document
        .activeIndexAt(position)
        .clamp(0, document.lines.length - 1);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        children: [
          Text(
            document.lines[index].text,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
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
  });
  final KugouFriendListenController controller;
  final Track track;
  final bool canControl;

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
    final canControl = widget.canControl && !controller.busy;
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final maximum = track.duration.inMilliseconds
        .clamp(1, 864000000)
        .toDouble();
    return Column(
      children: [
        MusicSlider(
          value: (_dragValue ?? position.inMilliseconds)
              .clamp(0, maximum)
              .toDouble(),
          max: maximum,
          onChanged: canControl
              ? (value) => setState(() => _dragValue = value)
              : null,
          onChangeEnd: canControl
              ? (value) async {
                  await controller.seek(Duration(milliseconds: value.round()));
                  if (mounted) setState(() => _dragValue = null);
                }
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(_time(position)), Text(_time(track.duration))],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(
              tooltip: playing ? '暂停' : '播放',
              onPressed: canControl && !controller.busy
                  ? () => controller.playback.setPlaying(!playing)
                  : null,
              icon: Icon(
                playing ? CupertinoIcons.pause_solid : CupertinoIcons.play_fill,
              ),
            ),
            const SizedBox(width: 12),
            IconButton(
              tooltip: '下一首',
              onPressed:
                  canControl && !controller.busy && controller.peer != null
                  ? controller.next
                  : null,
              icon: const Icon(CupertinoIcons.forward_end_fill),
            ),
          ],
        ),
      ],
    );
  }
}

class _RoomChat extends StatefulWidget {
  const _RoomChat(this.controller);
  final KugouFriendListenController controller;

  @override
  State<_RoomChat> createState() => _RoomChatState();
}

class _RoomChatState extends State<_RoomChat> {
  final _text = TextEditingController();
  Timer? _updates;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.refreshChat());
    _updates = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(widget.controller.refreshChat());
    });
  }

  @override
  void dispose() {
    _updates?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final ok = await widget.controller.send(text);
    if (ok && mounted && _text.text.trim() == text) _text.clear();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final rows = widget.controller.messages.reversed.toList(growable: false);
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '正在一起听',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: ListView.builder(
              reverse: true,
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final item = rows[index];
                return ListTile(
                  key: ValueKey(item.id),
                  leading: PlatformAvatar(
                    url:
                        item.userId == widget.controller.repository.owner.userId
                        ? widget.controller.repository.owner.avatarUrl
                        : widget.controller.peer?.avatar ?? '',
                    size: 34,
                  ),
                  title: Text(item.name),
                  subtitle: Text(item.text),
                );
              },
            ),
          ),
          if (widget.controller.error.isNotEmpty)
            Text(widget.controller.error, textAlign: TextAlign.center),
          PlatformCommentComposer(
            controller: _text,
            sending: widget.controller.busy,
            onSend: _send,
            keyboardVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
            hintText: '我来说说',
            sendLabel: '发送消息',
            singleLine: true,
          ),
        ],
      );
    },
  );
}

class KugouFriendListenInvitesPage extends ConsumerStatefulWidget {
  const KugouFriendListenInvitesPage(this.owner, {super.key});
  final PlatformSession owner;

  @override
  ConsumerState<KugouFriendListenInvitesPage> createState() =>
      _KugouFriendListenInvitesState();
}

class _KugouFriendListenInvitesState
    extends ConsumerState<KugouFriendListenInvitesPage> {
  late Future<List<KugouFriendInvitation>> _received = _read();
  bool _joining = false;

  Future<List<KugouFriendInvitation>> _read() => KugouFriendListenRepository(
    ref.read(kugouSocialRepositoryProvider).api,
    widget.owner,
  ).invitations();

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
    final joined = await controller.join(invite);
    if (!mounted) return;
    setState(() => _joining = false);
    if (joined) {
      openKugouSocialPage(context, KugouFriendListenPage(widget.owner));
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
              if (snapshot.hasError) {
                return Center(
                  child: TextButton(
                    onPressed: _refresh,
                    child: const Text('暂时无法读取邀请，点击重试'),
                  ),
                );
              }
              final rows = snapshot.data;
              if (rows == null) {
                return const Center(child: CupertinoActivityIndicator());
              }
              return RefreshIndicator(
                onRefresh: _refresh,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.isEmpty ? 1 : rows.length,
                  itemBuilder: (context, index) {
                    if (rows.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('暂时没有双人邀请')),
                      );
                    }
                    final invite = rows[index];
                    return ListTile(
                      leading: GestureDetector(
                        onTap: () => openKugouSocialPage(
                          context,
                          KugouUserProfilePage(widget.owner, invite.inviter),
                        ),
                        child: PlatformAvatar(
                          url: invite.inviter.avatar,
                          size: 46,
                        ),
                      ),
                      title: Text(invite.inviter.displayName),
                      subtitle: Text(
                        invite.song.isEmpty ? '邀请你一起听歌' : invite.song,
                      ),
                      trailing: TextButton(
                        onPressed: _joining ? null : () => _join(invite),
                        child: const Text('加入'),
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
