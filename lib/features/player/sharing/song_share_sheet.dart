import '../../../shared/widgets/beta_selection_controls.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/avatar_media_bridge.dart';
import '../../../core/platform/share_bridge.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';
import 'song_share.dart';
import 'song_share_recipients.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../themes/personal_style.dart';

Future<void> showSongShareSheet(BuildContext context, Track track) =>
    _showMusicShareSheet(context, SongShareSheet(track: track));

/// Public playlists use their platform identity. Local collections and
/// platforms without private messaging share their display information.
Future<void> showPlaylistShareSheet(
  BuildContext context, {
  MusicPlatform? platform,
  String? playlistId,
  required String title,
  required String cover,
  String? publicUrl,
  String? description,
  String label = '歌单',
}) {
  final id = playlistId?.trim() ?? '';
  final url =
      publicUrl ??
      switch (platform) {
        MusicPlatform.netease when RegExp(r'^[1-9][0-9]*$').hasMatch(id) =>
          Uri.https('music.163.com', '/playlist', {'id': id}).toString(),
        MusicPlatform.kugou
            when RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id) =>
          Uri.https('www.kugou.com', '/songlist/gcid_$id/').toString(),
        _ => null,
      };
  return _showMusicShareSheet(
    context,
    SongShareSheet(
      platform: url == null ? null : platform,
      resourceKind: 'playlist',
      resourceId: id,
      resourceLabel: label,
      resourceTitle: title,
      resourceSubtitle: description ?? label,
      resourceCover: cover,
      resourceUrl: url,
    ),
  );
}

Future<void> _showMusicShareSheet(BuildContext context, SongShareSheet sheet) =>
    showLiquidGlassBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      followKeyboard: true,
      blurSigma: 0,
      showDecorativeGlow: false,
      showTopHighlight: false,
      showDragHandle: true,
      surfaceColorBuilder: (context) => Theme.of(context).colorScheme.surface,
      builder: (_) => sheet,
    );

class SongShareSheet extends ConsumerStatefulWidget {
  const SongShareSheet({
    this.track,
    this.platform,
    this.resourceKind = 'song',
    this.resourceLabel,
    this.resourceId,
    this.resourceTitle,
    this.resourceSubtitle,
    this.resourceCover,
    this.resourceUrl,
    super.key,
  });
  final Track? track;
  final MusicPlatform? platform;
  final String resourceKind;
  final String? resourceLabel;
  final String? resourceId, resourceTitle, resourceSubtitle, resourceCover;
  final String? resourceUrl;

  @override
  ConsumerState<SongShareSheet> createState() => _SongShareSheetState();
}

class _SongShareSheetState extends ConsumerState<SongShareSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _page;
  Uint8List? _poster;
  bool _busy = false, _otherShares = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _page = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _showOtherShares(bool show) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _otherShares = show);
    if (MediaQuery.disableAnimationsOf(context)) {
      _page.value = show ? 1 : 0;
    } else if (show) {
      _page.forward();
    } else {
      _page.reverse();
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = error is PlatformException
              ? error.message ?? '操作失败，请重试'
              : '操作失败，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final url =
        widget.resourceUrl ?? (track == null ? null : songShareUrl(track));
    final title = widget.resourceTitle ?? track!.title;
    final subtitle = widget.resourceSubtitle ?? track?.artist ?? '';
    final label = widget.resourceLabel ?? (track == null ? '歌单' : '歌曲');
    final shareText = [
      title,
      if (url != null) url else if (subtitle.isNotEmpty) subtitle,
    ].join('\n');
    final requiredPlatform =
        widget.platform ??
        switch (track?.source) {
          TrackSource.netease => MusicPlatform.netease,
          TrackSource.kugou => MusicPlatform.kugou,
          _ => null,
        };
    final owner = requiredPlatform == null
        ? null
        : ref.watch(platformAccountProvider).value;
    final template = ref.watch(personalStyleProvider.select((s) => s.poster));
    ref.listen(personalStyleProvider.select((s) => s.poster), (_, _) {
      if (mounted) setState(() => _poster = null);
    });
    final canMessage = owner != null && owner.platform == requiredPlatform;
    final external = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SongShareHeader(
            title: canMessage ? '其他分享' : '分享$label',
            backLabel: canMessage ? '返回' : '取消',
            onBack: canMessage
                ? () => _showOtherShares(false)
                : () => Navigator.of(context).maybePop(),
          ),
          ShareResourcePreview(
            cover: widget.resourceCover ?? track?.coverAsset ?? '',
            title: title,
            subtitle: subtitle,
            kindLabel: label,
          ),
          const SizedBox(height: 20),
          if (track != null && _poster != null) ...[
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.memory(
                    _poster!,
                    semanticLabel: '${track.title}分享海报',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            BetaActionButton.outlinedIcon(
              onPressed: _busy
                  ? null
                  : () => _perform(() async {
                      await AvatarMediaBridge.channel.invokeMethod<
                        String
                      >('saveImage', {
                        'bytes': _poster!,
                        'mimeType': 'image/png',
                        'fileName':
                            'mesting_song_${DateTime.now().millisecondsSinceEpoch}.png',
                      });
                      if (mounted) setState(() => _message = '海报已保存到相册');
                    }),
              icon: const Icon(CupertinoIcons.arrow_down_to_line),
              label: const Text('保存海报'),
            ),
          ] else if (track != null)
            BetaActionButton.outlinedIcon(
              onPressed: _busy
                  ? null
                  : () => _perform(() async {
                      final image = await generateSongPoster(
                        track,
                        template: template,
                        fontFamily: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.fontFamily,
                      );
                      if (mounted &&
                          ref.read(personalStyleProvider).poster == template) {
                        setState(() => _poster = image);
                      }
                    }),
              icon: const Icon(CupertinoIcons.photo),
              label: const Text('生成分享海报'),
            ),
          const SizedBox(height: 8),
          BetaActionButton.icon(
            onPressed: _busy || url == null
                ? null
                : () => _perform(() async {
                    await ShareBridge.shareToWeChat(url);
                    if (mounted) setState(() => _message = '已打开微信分享');
                  }),
            icon: const Icon(CupertinoIcons.chat_bubble_2),
            label: const Text('分享链接给微信好友'),
          ),
          const SizedBox(height: 8),
          BetaActionButton.outlinedIcon(
            onPressed: _busy
                ? null
                : () => _perform(() async {
                    await Clipboard.setData(
                      ClipboardData(text: url ?? shareText),
                    );
                    if (mounted) {
                      setState(
                        () => _message = url == null ? '已复制分享内容' : '已复制链接',
                      );
                    }
                  }),
            icon: const Icon(CupertinoIcons.doc_on_doc),
            label: Text(url == null ? '复制分享内容' : '复制链接'),
          ),
          const SizedBox(height: 8),
          BetaActionButton.outlinedIcon(
            onPressed: _busy
                ? null
                : () => _perform(() async {
                    await ShareBridge.shareText(shareText, title: title);
                    if (mounted) setState(() => _message = '已打开系统分享');
                  }),
            icon: const Icon(CupertinoIcons.share),
            label: Text(url == null ? '通过其他应用分享' : '通过其他应用分享链接'),
          ),
          if (track != null && url == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('这首歌暂无公开链接，可以生成海报分享。'),
            ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Center(child: CupertinoActivityIndicator()),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(_message!, textAlign: TextAlign.center),
              ),
            ),
        ],
      ),
    );
    if (!canMessage) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .86,
        ),
        child: external,
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) => SizedBox(
        height: (MediaQuery.sizeOf(context).height * .9).clamp(
          0.0,
          bounds.maxHeight,
        ),
        child: PopScope(
          canPop: !_otherShares,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _otherShares) _showOtherShares(false);
          },
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _sharePage(
                  foreground: !_otherShares,
                  fade: Tween<double>(begin: 1, end: 0),
                  slide: Tween<Offset>(
                    begin: Offset.zero,
                    end: const Offset(-.12, 0),
                  ),
                  child: SongShareRecipients(
                    key: ObjectKey(owner),
                    track: track,
                    owner: owner,
                    resourceKind: widget.resourceKind,
                    resourceLabel: label,
                    resourceId: widget.resourceId,
                    resourceTitle: title,
                    resourceSubtitle: subtitle,
                    resourceCover: widget.resourceCover,
                    resourceUrl: url,
                    onOtherShares: () => _showOtherShares(true),
                    onCancel: () => Navigator.of(context).maybePop(),
                  ),
                ),
                _sharePage(
                  foreground: _otherShares,
                  fade: Tween<double>(begin: 0, end: 1),
                  slide: Tween<Offset>(
                    begin: const Offset(.12, 0),
                    end: Offset.zero,
                  ),
                  child: external,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Retain both pages' fields and scroll positions. Only the destination
  /// receives pointer, focus and accessibility actions during the slide.
  Widget _sharePage({
    required bool foreground,
    required Tween<double> fade,
    required Tween<Offset> slide,
    required Widget child,
  }) => AnimatedBuilder(
    animation: _page,
    child: IgnorePointer(
      ignoring: !foreground,
      child: ExcludeFocus(
        excluding: !foreground,
        child: ExcludeSemantics(
          excluding: !foreground,
          child: SlideTransition(
            textDirection: Directionality.of(context),
            position: _page
                .drive(CurveTween(curve: Curves.easeInOutCubic))
                .drive(slide),
            child: FadeTransition(opacity: _page.drive(fade), child: child),
          ),
        ),
      ),
    ),
    builder: (context, child) => Offstage(
      offstage: !foreground && (_page.isDismissed || _page.isCompleted),
      child: child,
    ),
  );
}
