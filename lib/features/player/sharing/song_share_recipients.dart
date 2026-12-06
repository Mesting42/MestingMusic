import '../../../core/platform/windows_desktop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../music_platform/data/kugou_social_repository.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/platform_artwork_providers.dart';
import '../../music_platform/netease/messages/netease_messages_repository.dart';
import '../../notifications/notification_target.dart';

class SongShareRecipients extends ConsumerStatefulWidget {
  const SongShareRecipients({
    this.track,
    required this.owner,
    required this.onOtherShares,
    required this.onCancel,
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
  final PlatformSession owner;
  final VoidCallback onOtherShares, onCancel;
  final String resourceKind;
  final String? resourceLabel;
  final String? resourceId, resourceTitle, resourceSubtitle, resourceCover;
  final String? resourceUrl;

  @override
  ConsumerState<SongShareRecipients> createState() =>
      _SongShareRecipientsState();
}

typedef _Recipient = ({String id, String name, String avatar, String subtitle});

class _SongShareRecipientsState extends ConsumerState<SongShareRecipients> {
  final _note = TextEditingController();
  final _contacts = <String, _Recipient>{};
  final _selected = <String>{};
  // A failed response can hide a successful send. Keep attempted recipients
  // disabled until the sheet closes to prevent duplicate automatic retries.
  final _attempted = <String, String>{};
  String _query = '';
  String? _error;
  bool _loading = false, _sending = false, _more = true;
  int _page = 0;

  String get _label =>
      widget.resourceLabel ?? (widget.track == null ? '歌单' : '歌曲');
  bool get _netease => widget.owner.platform == MusicPlatform.netease;
  String get _resourceId => widget.resourceId?.trim().isNotEmpty == true
      ? widget.resourceId!.trim()
      : NoticeTarget.identifier(widget.track?.platformSongId ?? '').isNotEmpty
      ? NoticeTarget.identifier(widget.track!.platformSongId)
      : (widget.track?.id.startsWith('netease_') ?? false)
      ? NoticeTarget.identifier(widget.track!.id.substring(8))
      : '';
  String get _resourceTitle => widget.resourceTitle ?? widget.track!.title;
  String get _resourceSubtitle =>
      widget.resourceSubtitle ?? widget.track!.artist;
  String get _resourceCover => widget.resourceCover ?? widget.track!.coverAsset;
  bool get _current {
    if (!mounted) return false;
    final account = ref.read(platformAccountProvider).value;
    return account?.ownerId == widget.owner.ownerId &&
        account?.token == widget.owner.token;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current || _loading || !_more) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<_Recipient> rows;
      final bool more;
      if (_netease) {
        final page = await ref
            .read(neteaseMessagesRepositoryProvider)
            .friends(_page * 50);
        rows = [
          for (final user in page)
            (
              id: user.id,
              name: user.name == user.id ? '网易云用户' : user.name,
              avatar: user.avatar,
              subtitle: user.subtitle,
            ),
        ];
        more = page.length >= 50;
      } else {
        final page = await ref
            .read(kugouSocialRepositoryProvider)
            .contacts(widget.owner, KugouContacts.following, page: _page + 1);
        rows = [
          for (final user in page.contacts)
            (
              id: user.id,
              name: user.displayName,
              avatar: user.avatar,
              subtitle: user.subtitle,
            ),
        ];
        more = page.hasMore;
      }
      if (!_current) return;
      setState(() {
        final before = _contacts.length;
        for (final row in rows) {
          if (NoticeTarget.identifier(row.id).isNotEmpty &&
              row.id != widget.owner.userId) {
            _contacts[row.id] = row;
          }
        }
        _page++;
        _more = more && _contacts.length > before;
      });
    } catch (_) {
      if (_current) setState(() => _error = '联系人读取失败，点击重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    if (!_current || _sending || _selected.isEmpty) return;
    final peers = _selected.toList();
    final note = _note.text.trim();
    final track = widget.track;
    final id = _resourceId;
    if (_netease && !RegExp(r'^\d+$').hasMatch(id)) {
      setState(() => _error = '缺少可分享的网易云资源编号');
      return;
    }
    final playlistText = [
      if (track == null) _resourceTitle,
      if (track == null && widget.resourceUrl != null) widget.resourceUrl!,
      if (note.isNotEmpty) note,
    ].join('\n');
    if (!_netease && track == null && playlistText.runes.length > 500) {
      setState(() => _error = '歌单链接和附言合计不能超过 500 字，请缩短附言');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    var confirmed = 0;
    try {
      for (final peer in peers) {
        if (!_current) break;
        var status = '发送结果待确认';
        try {
          if (_netease) {
            await ref
                .read(neteaseMessagesRepositoryProvider)
                .sendResource(
                  peer,
                  NeteaseChatShare(
                    widget.resourceKind,
                    id,
                    _resourceTitle,
                    track: widget.resourceKind == 'song' ? track : null,
                    cover: _resourceCover,
                  ),
                  note,
                );
            status = '已提交';
            confirmed++;
          } else {
            final social = ref.read(kugouSocialRepositoryProvider);
            final target = NoticeTarget(
              kind: NoticeTargetKind.conversation,
              id: peer,
              name: _contacts[peer]?.name ?? '',
              tag: NoticeTarget.kugouConversationTag(widget.owner.userId, peer),
              category: 'privateMessage',
            );
            if (track != null) {
              await social.sendSong(widget.owner, target, track);
              if (_current) {
                ref
                    .read(platformArtworkRepositoryProvider)
                    .rememberKugouCover(track);
              }
              status = '歌曲已提交';
              confirmed++;
            } else {
              // One text request preserves the link and note together.
              await social.send(widget.owner, target, playlistText);
              status = '$_label链接已提交';
              confirmed++;
            }
            if (track != null && note.isNotEmpty && _current) {
              status = '歌曲已提交，附言待确认';
              await social.send(widget.owner, target, note);
              status = '歌曲和附言已提交';
            }
          }
        } catch (_) {
          // Report this recipient individually and continue with the batch.
        }
        if (!_current) break;
        setState(() {
          _attempted[peer] = status;
          _selected.remove(peer);
        });
      }
      if (mounted && _current && confirmed > 0) {
        showMusicNotice(
          context,
          icon: Icons.check_rounded,
          title: '$_label分享成功',
          message: '已发送给 $confirmed 位收件人',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _netease ? const Color(0xFFDF4149) : scheme.primary;
    final rows = _contacts.values
        .where((row) => row.name.toLowerCase().contains(_query))
        .toList();
    final label = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant);
    final card = BoxDecoration(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(20),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: LayoutBuilder(
        builder: (context, bounds) {
          // With a short landscape/IME viewport, keep the recipient search
          // reachable while allowing the entire body to scroll.
          final compact = bounds.maxHeight < 310;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SongShareHeader(
                title: _netease ? '网易云私信' : '酷狗私信',
                onBack: _sending ? null : widget.onCancel,
                accent: accent,
                showSend: true,
                onSend: _sending || _selected.isEmpty ? null : _send,
                sending: _sending,
                onOtherShares: _sending ? null : widget.onOtherShares,
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.only(top: compact ? 3 : 12, bottom: 8),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.manual,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                      child: Text('私信内容', style: label),
                    ),
                    DecoratedBox(
                      decoration: card,
                      child: Column(
                        children: [
                          ShareResourcePreview(
                            cover: _resourceCover,
                            title: _resourceTitle,
                            subtitle: _resourceSubtitle,
                            kindLabel: _label,
                          ),
                          Divider(
                            height: 1,
                            color: scheme.outlineVariant,
                            indent: 66,
                            endIndent: 14,
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                            child: TextField(
                              controller: _note,
                              enabled: !_sending,
                              maxLength: 500,
                              maxLines: 3,
                              minLines: 1,
                              decoration: const InputDecoration(
                                hintText: '附言（选填）',
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                counterText: '',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 22, 10, 8),
                      child: Row(
                        children: [
                          Expanded(child: Text('收件人', style: label)),
                          Text('已选择 ${_selected.length} 人', style: label),
                        ],
                      ),
                    ),
                    // Inline search and recipient rows share one viewport.
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SizedBox(
                        height: 44,
                        child: CupertinoSearchTextField(
                          key: const ValueKey('private-share-search'),
                          placeholder: '搜索关注的人',
                          style: TextStyle(color: scheme.onSurface),
                          placeholderStyle: TextStyle(
                            color: scheme.onSurfaceVariant,
                          ),
                          itemColor: scheme.onSurfaceVariant,
                          itemSize: 18,
                          onChanged: (text) => setState(
                            () => _query = text.trim().toLowerCase(),
                          ),
                        ),
                      ),
                    ),
                    if (rows.isNotEmpty)
                      Material(
                        color: card.color,
                        borderRadius: card.borderRadius as BorderRadius?,
                        clipBehavior: Clip.antiAlias,
                        child: Theme(
                          data: isWindowsDesktop
                              ? Theme.of(context).copyWith(
                                  splashFactory: NoSplash.splashFactory,
                                  highlightColor: Colors.transparent,
                                  hoverColor: Colors.transparent,
                                )
                              : Theme.of(context),
                          child: Column(
                            children: [
                              for (var i = 0; i < rows.length; i++) ...[
                                if (i > 0)
                                  Divider(
                                    height: 1,
                                    color: scheme.outlineVariant,
                                    indent: 56,
                                    endIndent: 14,
                                  ),
                                _recipientTile(rows[i], accent),
                              ],
                            ],
                          ),
                        ),
                      ),
                    if (rows.isEmpty && !_loading && _error == null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _query.isEmpty ? '没有可选联系人' : '已加载的联系人中没有匹配项',
                        ),
                      ),
                    if (_loading)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: BetaActivityIndicator(color: accent),
                        ),
                      ),
                    if (_error != null) Text(_error!),
                    if (_more && !_loading)
                      TextButton(
                        onPressed: _load,
                        child: Text(_error == null ? '加载更多联系人' : '重试读取联系人'),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _recipientTile(_Recipient recipient, Color accent) {
    final status = _attempted[recipient.id];
    final description = status ?? recipient.subtitle;
    final checked = _selected.contains(recipient.id);
    final scheme = Theme.of(context).colorScheme;
    final available = !_sending && status == null;
    return Semantics(
      checked: checked,
      enabled: available,
      child: ListTile(
        // The row becomes read-only after sending. Status and identity retain
        // their explicit theme colors instead of Material's disabled tint.
        textColor: scheme.onSurface,
        splashColor: isWindowsDesktop ? Colors.transparent : null,
        hoverColor: isWindowsDesktop ? Colors.transparent : null,
        enabled: available,
        onTap: status != null || _sending
            ? null
            : () => setState(() {
                if (!_selected.add(recipient.id)) {
                  _selected.remove(recipient.id);
                }
              }),
        leading: ClipOval(
          child: SizedBox.square(
            dimension: 36,
            child: recipient.avatar.isEmpty
                ? const Icon(Icons.person_outline_rounded)
                : ArtworkImage(uri: recipient.avatar, fit: BoxFit.cover),
          ),
        ),
        title: Text(
          recipient.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: scheme.onSurface),
        ),
        subtitle: description.isEmpty
            ? null
            : Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
        trailing: Icon(
          checked || status?.contains('已提交') == true
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          color: checked || status?.contains('已提交') == true
              ? accent
              : Theme.of(context).colorScheme.outline,
          size: 22,
        ),
      ),
    );
  }
}

class SongShareHeader extends StatelessWidget {
  const SongShareHeader({
    required this.title,
    required this.onBack,
    this.backLabel = '取消',
    this.showSend = false,
    this.sending = false,
    this.onSend,
    this.onOtherShares,
    this.accent,
    super.key,
  });

  final String title, backLabel;
  final bool showSend, sending;
  final VoidCallback? onBack, onSend;
  final VoidCallback? onOtherShares;
  final Color? accent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: LayoutBuilder(
      builder: (context, bounds) {
        // Symmetric space keeps the title on the page centre even when the
        // right edge has two actions. The send button retains its width in flight.
        final gutter = showSend
            ? (bounds.maxWidth * .30).clamp(88.0, 112.0)
            : 70.0;
        return Row(
          children: [
            SizedBox(
              width: gutter,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _action(context, backLabel, onBack),
              ),
            ),
            Expanded(
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              width: gutter,
              child: showSend
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Flexible(
                          child: IconButton(
                            tooltip: '其他分享',
                            onPressed: onOtherShares,
                            padding: EdgeInsets.zero,
                            icon: Icon(Icons.more_horiz_rounded, color: accent),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _action(
                          context,
                          '发送',
                          onSend,
                          width: 52,
                          loading: sending,
                        ),
                      ],
                    )
                  : null,
            ),
          ],
        );
      },
    ),
  );

  Widget _action(
    BuildContext context,
    String text,
    VoidCallback? action, {
    double? width,
    bool loading = false,
  }) => BetaGlassButton(
    width: width,
    height: 42,
    horizontalPadding: width == null ? 12 : 0,
    label: loading ? '正在发送' : text,
    onPressed: action,
    loading: loading,
    child: Text(
      text,
      style: TextStyle(
        color: action == null
            ? Theme.of(context).colorScheme.onSurfaceVariant
            : accent,
        fontWeight: FontWeight.w600,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class SongShareTrackPreview extends StatelessWidget {
  const SongShareTrackPreview({required this.track, super.key});
  final Track track;

  @override
  Widget build(BuildContext context) => ShareResourcePreview(
    cover: track.coverAsset,
    title: track.title,
    subtitle: track.artist,
    kindLabel: '歌曲',
  );
}

/// Shared resource preview keeps song and playlist private messages visually
/// identical while allowing each transport to retain its own resource kind.
class ShareResourcePreview extends StatelessWidget {
  const ShareResourcePreview({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.kindLabel,
    super.key,
  });

  final String cover, title, subtitle, kindLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 5, 14, 5),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: ArtworkImage(
          uri: cover,
          width: 46,
          height: 46,
          fit: BoxFit.cover,
        ),
      ),
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      trailing: Text(
        kindLabel,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
    );
  }
}
