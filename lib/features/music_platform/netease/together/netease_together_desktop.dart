part of 'netease_together_panel.dart';

/// The desktop room uses one stable frame for inviting, waiting and listening.
class _DesktopTogetherRoom extends StatefulWidget {
  const _DesktopTogetherRoom({
    required this.controller,
    required this.track,
    required this.friends,
    required this.loadingFriends,
    required this.friendError,
    required this.invitation,
    required this.localNotice,
    required this.pasteInvitation,
    required this.loadFriends,
    required this.chooseFriend,
    super.key,
  });

  final NeteaseTogetherController controller;
  final Track track;
  final List<NeteasePerson> friends;
  final bool loadingFriends;
  final String? friendError, invitation, localNotice;
  final Future<void> Function() pasteInvitation, loadFriends, chooseFriend;

  @override
  State<_DesktopTogetherRoom> createState() => _DesktopTogetherRoomState();
}

class _DesktopTogetherRoomState extends State<_DesktopTogetherRoom> {
  String _query = '';
  String? _inviting, _feedback;
  bool _refreshing = false;
  bool _accepting = false;
  bool _selectingFriend = false;
  String? _previousRoom, _previousPeer, _enteringPeer;
  NeteaseTogetherController get _room => widget.controller;

  @override
  void initState() {
    super.initState();
    _previousRoom = _room.roomId;
    _previousPeer = _room.peers.firstOrNull?.id;
    _room.addListener(_roomChanged);
  }

  @override
  void dispose() {
    _room.removeListener(_roomChanged);
    super.dispose();
  }

  void _roomChanged() {
    final room = _room.roomId;
    final peer = _room.peers.firstOrNull?.id;
    // Restoring an already joined room is not a new arrival.
    if (room == null || peer == null) {
      _enteringPeer = null;
    } else if (peer != _previousPeer && (room == _previousRoom || _accepting)) {
      _enteringPeer = peer;
      _selectingFriend = false;
    }
    _previousRoom = room;
    _previousPeer = peer;
    setState(() {});
  }

  Future<void> _invite(NeteasePerson friend) async {
    if (_room.busy || _inviting != null) return;
    setState(() {
      _inviting = friend.id;
      _feedback = null;
    });
    try {
      await _room.invite(friend);
    } finally {
      if (mounted) {
        setState(() {
          _inviting = null;
          if (_room.active && _room.error == null) _selectingFriend = false;
        });
      }
    }
  }

  Future<void> _refresh() async {
    if (_refreshing || _room.busy) return;
    setState(() => _refreshing = true);
    try {
      await _room.restore();
      if (mounted && _room.canInvitePeer) await widget.loadFriends();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _accept() async {
    final invitation = widget.invitation;
    if (invitation == null || _accepting) return;
    _accepting = true;
    try {
      if (await _room.acceptInvitation(invitation) && mounted) {
        Navigator.of(context).pop(true);
      }
    } finally {
      _accepting = false;
    }
  }

  Widget _iconButton({
    required BuildContext context,
    required String tooltip,
    required Widget icon,
    required VoidCallback? onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(30),
        minimumSize: const Size.square(30),
        padding: EdgeInsets.zero,
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: scheme.onSurfaceVariant,
        overlayColor: scheme.primary.withValues(alpha: .10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: icon,
    );
  }

  Future<void> _copyLink() async {
    if (!_room.active) await _room.create();
    if (!mounted || _room.invitationLink.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _room.invitationLink));
    if (mounted) setState(() => _feedback = '已复制邀请链接');
  }

  @override
  Widget build(BuildContext context) {
    return KugouRoomVisuals(
      uri: widget.track.coverAsset,
      builder: (context, artwork) {
        final applicationTheme = MusicApplicationTheme.of(context);
        final dark =
            applicationTheme.brightness == Brightness.dark ||
            Theme.of(context).brightness == Brightness.dark;
        final brightness = dark ? Brightness.dark : Brightness.light;
        final accent = artwork.background == null
            ? const Color(0xffb98b5b)
            : artwork.color;
        final hsl = HSLColor.fromColor(accent);
        final highlight = hsl.withLightness(dark ? .72 : .35).toColor();
        final scheme = ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(primary: highlight);
        final base = dark ? const Color(0xff21201e) : const Color(0xfffaf8f5);
        return Theme(
          data: applicationTheme.copyWith(
            colorScheme: scheme,
            brightness: brightness,
          ),
          child: Material(
            color: Color.lerp(base, accent, dark ? .09 : .04),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: highlight.withValues(alpha: .38)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Builder(builder: (context) => _buildContent(context)),
          ),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selectingFriend =
        _inviting != null ||
        !_room.active ||
        (_selectingFriend && _room.canInvitePeer);
    final status =
        _room.error ?? _feedback ?? widget.localNotice ?? _room.notice;
    final track = widget.track;
    final cover = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ArtworkImage(uri: track.coverAsset, decodeWidth: 320),
          ),
        ),
        const SizedBox(height: 9),
        Text(
          track.title,
          style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurface),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          track.artist,
          style: TextStyle(color: scheme.onSurfaceVariant),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.invitation != null && !_room.active) ...[
          Text('朋友邀请你一起听', style: TextStyle(color: scheme.onSurface)),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: _room.busy ? null : _accept,
              child: const Text('接受邀请'),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (selectingFriend)
          _buildInvitations(context)
        else
          _buildMembers(context),
        if (status != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _room.error == null
                      ? scheme.onSurfaceVariant
                      : scheme.error,
                ),
              ),
            ),
          ),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 13),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 9,
            children: [
              _iconButton(
                context: context,
                tooltip: '返回',
                icon: const Icon(CupertinoIcons.chevron_back, size: 18),
                onPressed: () {
                  if (_selectingFriend && _room.active) {
                    setState(() => _selectingFriend = false);
                  } else {
                    Navigator.of(context).maybePop();
                  }
                },
              ),
              Expanded(
                child: Text(
                  '一起听',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
              _iconButton(
                context: context,
                tooltip: '同步诊断',
                icon: const Icon(CupertinoIcons.doc_text_search, size: 18),
                onPressed: () => Navigator.of(context).push(
                  betaContentRoute<void>(
                    TogetherSyncDiagnosticsPage(controller: _room),
                  ),
                ),
              ),
              _iconButton(
                context: context,
                tooltip: '刷新一起听',
                onPressed: _room.busy || _refreshing ? null : _refresh,
                icon: _refreshing
                    ? BetaActivityIndicator(radius: 8, color: scheme.primary)
                    : const Icon(CupertinoIcons.refresh, size: 18),
              ),
            ],
          ),
          const Divider(),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, bounds) {
              if (bounds.maxWidth < 370) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 94, child: cover),
                    const SizedBox(height: 16),
                    body,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: bounds.maxWidth * .29, child: cover),
                  const SizedBox(width: 20),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: .5),
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 20),
                        child: body,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          const Divider(),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 6,
            overflowSpacing: 6,
            children: [
              if (_room.active)
                Text(
                  '返回后仍会继续同步',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                TextButton(
                  onPressed: _room.busy ? null : widget.pasteInvitation,
                  child: const Text('粘贴邀请链接'),
                ),
              if (_room.canInvitePeer)
                OutlinedButton.icon(
                  onPressed: _room.busy ? null : _copyLink,
                  icon: const Icon(CupertinoIcons.link, size: 16),
                  label: const Text('复制邀请链接'),
                ),
              if (_room.active)
                TextButton(
                  key: const ValueKey('together-panel-exit'),
                  onPressed: _room.busy
                      ? null
                      : () => confirmNeteaseTogetherExit(context, _room),
                  child: Text('退出一起听', style: TextStyle(color: scheme.error)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInvitations(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final query = _query.trim().toLowerCase();
    final friends = widget.friends
        .where((friend) => friend.name.toLowerCase().contains(query))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '邀请好友',
          style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurface),
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
            color: scheme.onSurface.withValues(alpha: .045),
          ),
          child: TextField(
            cursorColor: const Color(0xffe00000),
            onChanged: (query) => setState(() => _query = query),
            style: TextStyle(color: scheme.onSurface),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                vertical: 10,
                horizontal: 12,
              ),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 38,
                height: 38,
              ),
              filled: false,
              prefixIcon: Icon(
                CupertinoIcons.search,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
              hintText: '搜索好友',
              hintStyle: TextStyle(color: scheme.onSurfaceVariant),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (widget.loadingFriends && friends.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(child: BetaActivityIndicator(color: scheme.primary)),
          )
        else if (friends.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              widget.friendError ?? '没有找到好友',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          )
        else
          SizedBox(
            height: (friends.length.clamp(1, 3) * 40).toDouble(),
            child: ListView.builder(
              primary: false,
              itemExtent: 40,
              itemCount: friends.length,
              itemBuilder: (context, index) {
                final friend = friends[index];
                return Row(
                  key: ValueKey(friend.id),
                  children: [
                    NeteasePersonAvatar(friend, size: 30),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        friend.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onSurface),
                      ),
                    ),
                    _iconButton(
                      context: context,
                      tooltip: '邀请${friend.name}一起听',
                      onPressed: _room.busy || _inviting != null
                          ? null
                          : () => _invite(friend),
                      icon: _inviting == friend.id
                          ? BetaActivityIndicator(
                              radius: 8,
                              color: scheme.primary,
                              label: '正在发送邀请',
                            )
                          : const Icon(CupertinoIcons.add, size: 17),
                    ),
                  ],
                );
              },
            ),
          ),
        if (widget.friendError != null && friends.isEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: widget.loadFriends,
              child: const Text('重试'),
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: _room.busy ? null : widget.chooseFriend,
            child: const Text('选择更多朋友'),
          ),
        ),
      ],
    );
  }

  Widget _buildMembers(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final self =
        _room.members.where((p) => p.id == _room.self.id).firstOrNull ??
        _room.self;
    final peer = _room.peers.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '正在一起听',
          style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurface),
        ),
        const SizedBox(height: 16),
        _connectedMembers(context, self, peer),
        const SizedBox(height: 8),
        const Divider(),
        Row(
          children: [
            Expanded(
              child: Text(
                _room.locationEnabled ? _room.distance.label : '双方距离',
                style: TextStyle(color: scheme.onSurface),
              ),
            ),
            TextButton(
              onPressed: _room.locating
                  ? null
                  : _room.locationEnabled
                  ? _room.disableLocation
                  : () => requestTogetherLocation(context, _room),
              child: Text(
                _room.locating
                    ? '获取中…'
                    : _room.locationEnabled
                    ? '关闭共享'
                    : '开启位置',
              ),
            ),
          ],
        ),
        if (_room.presenceNotice case final notice?)
          Text(notice, style: TextStyle(color: scheme.onSurfaceVariant)),
        Wrap(
          children: [
            if (_room.locationEnabled)
              TextButton(
                onPressed: _room.locating ? null : _room.enableLocation,
                child: const Text('刷新当前位置'),
              ),
            TextButton(
              onPressed: _room.busy ? null : _room.shareCurrentQueue,
              child: const Text('共享当前待播列表'),
            ),
            if (_room.sharedTracks.isNotEmpty)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('共享待播列表'),
                    content: SizedBox(
                      width: 540,
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final song in _room.sharedTracks)
                            EditorialTrackRow(
                              track: song,
                              contextTracks: _room.sharedTracks,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                child: const Text('查看共享列表'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _connectedMembers(
    BuildContext context,
    NeteasePerson self,
    NeteasePerson? peer,
  ) {
    final color = Theme.of(context).colorScheme.primary;
    Widget frame(double progress) => LayoutBuilder(
      builder: (context, bounds) {
        // Start at the two waiting positions. The finished portraits are
        // separated by one diameter with a slight shared rim.
        final travel = (bounds.maxWidth / 4 - 23).clamp(0.0, double.infinity);
        final shift = peer == null ? 0.0 : travel * progress;
        return Stack(
          alignment: Alignment.topCenter,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _member(context, self, drift: shift)),
                Expanded(child: _member(context, peer, drift: -shift)),
              ],
            ),
            if (peer != null && progress >= .985)
              Positioned(
                top: 13,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(CupertinoIcons.link, size: 16, color: color),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
    if (peer == null ||
        _enteringPeer != peer.id ||
        MediaQuery.disableAnimationsOf(context)) {
      return frame(1);
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey<String?>(peer.id),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 440),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) => frame(progress),
      onEnd: () {
        if (mounted && _enteringPeer == peer.id) {
          setState(() => _enteringPeer = null);
        }
      },
    );
  }

  Widget _member(
    BuildContext context,
    NeteasePerson? person, {
    required double drift,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final avatar = person == null
        ? _iconButton(
            context: context,
            tooltip: '邀请好友',
            onPressed: _room.busy
                ? null
                : () => setState(() => _selectingFriend = true),
            icon: const Icon(CupertinoIcons.add, size: 19),
          )
        : NeteasePersonAvatar(person, size: 48);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 50,
          child: Center(
            child: Transform.translate(offset: Offset(drift, 0), child: avatar),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          person?.name ?? '等待好友加入',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: person == null ? scheme.onSurfaceVariant : scheme.onSurface,
          ),
        ),
      ],
    );
  }
}
