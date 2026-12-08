import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/share_bridge.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/music_notice.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/presentation/kugou_social_pages.dart';
import '../music_platform/presentation/platform_avatar.dart';
import '../music_platform/presentation/platform_design.dart';
import '../notifications/notification_models.dart';
import 'kugou_concept_pair_repository.dart';
import 'kugou_friend_listen_repository.dart';

class KugouFriendListenReport extends ConsumerStatefulWidget {
  const KugouFriendListenReport({
    required this.owner,
    required this.peerId,
    this.roomId = '',
    this.conceptPeer,
    super.key,
  });
  final PlatformSession owner;
  final String peerId, roomId;
  final KugouContact? conceptPeer;

  @override
  ConsumerState<KugouFriendListenReport> createState() =>
      _KugouFriendListenReportState();
}

class _KugouFriendListenReportState
    extends ConsumerState<KugouFriendListenReport> {
  final _poster = GlobalKey();
  late Future<Map<String, dynamic>> _data = _load();
  bool _sharing = false;
  bool get _partner => widget.roomId.isEmpty;

  Future<Map<String, dynamic>> _load() {
    final api = ref.read(kugouSocialRepositoryProvider).api;
    if (widget.conceptPeer case final peer?) {
      return KugouConceptPairRepository(
        api,
        widget.owner,
      ).officialSessionReport(widget.roomId, peer: peer);
    }
    return KugouFriendListenRepository(
      api,
      widget.owner,
    ).report(widget.peerId, widget.roomId);
  }

  Future<void> _share() async {
    final boundary = _poster.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || _sharing) return;
    setState(() => _sharing = true);
    ui.Image? image;
    try {
      image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted || bytes == null) return;
      ref.read(kugouSocialRepositoryProvider).api.check(widget.owner);
      await ShareBridge.sharePng(bytes.buffer.asUint8List(), title: '分享听歌报告');
    } on Object {
      if (mounted) {
        showMusicNotice(
          context,
          icon: CupertinoIcons.info_circle,
          title: '暂时无法分享听歌报告',
          message: '',
        );
      }
    } finally {
      image?.dispose();
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    title: _partner ? '缘分报告' : '我们的一起听',
    centerTitle: true,
    musicChrome: false,
    child: !kugouSocialOwnerIsCurrent(ref, widget.owner)
        ? const Center(child: Text('酷狗账号已变化'))
        : FutureBuilder<Map<String, dynamic>>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                final error = snapshot.error;
                return Center(
                  child: TextButton(
                    onPressed: () => setState(() => _data = _load()),
                    child: Text(
                      error is KugouOfficialException
                          ? '${error.message}，点击重试'
                          : '暂时无法读取报告，点击重试',
                    ),
                  ),
                );
              }
              final data = snapshot.data;
              if (data == null) {
                return const Center(child: CupertinoActivityIndicator());
              }
              final name = noticeText(data['toNickName'], 60);
              final avatar = PlatformSession.picture(data['toUserLogo']);
              return ListView(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
                children: [
                  RepaintBoundary(
                    key: _poster,
                    child: _ReportPoster(data: data, partner: _partner),
                  ),
                  const SizedBox(height: 14),
                  BetaGlassButton(
                    loading: _sharing,
                    onPressed: _sharing ? null : _share,
                    child: const Text('分享听歌报告'),
                  ),
                  if (!_partner && name.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 22),
                      child: ListTile(
                        leading: GestureDetector(
                          onTap: () => openKugouSocialPage(
                            context,
                            KugouUserProfilePage(
                              widget.owner,
                              KugouContact(
                                id: widget.peerId,
                                name: name,
                                avatar: avatar,
                              ),
                            ),
                          ),
                          child: PlatformAvatar(url: avatar, size: 44),
                        ),
                        title: Text(name),
                        trailing: TextButton(
                          onPressed: () => openKugouSocialPage(
                            context,
                            KugouFriendListenReport(
                              owner: widget.owner,
                              peerId: widget.peerId,
                            ),
                          ),
                          child: const Text('缘分报告'),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
  );
}

class _ReportPoster extends StatelessWidget {
  const _ReportPoster({required this.data, required this.partner});
  final Map<String, dynamic> data;
  final bool partner;

  @override
  Widget build(BuildContext context) {
    final duration = int.tryParse(
      '${data[partner ? 'totalDuration' : 'duration']}',
    );
    final count = int.tryParse(
      '${data[partner ? 'totalSongCount' : 'songCount']}',
    );
    final mine = noticeText(data['nickName'], 50);
    final other = noticeText(data['toNickName'], 50);
    final rank = noticeRows(data['rank_song']).take(3);
    final minutes = (duration ?? 0) / 60;
    // These are the same time brackets used by the published report script.
    final relation = switch (minutes) {
      <= 30 => '初遇心动',
      <= 90 => '耳尖触电',
      <= 180 => '心跳同频',
      <= 300 => '知音相遇',
      _ => '灵魂伴侣',
    };
    final favorite = noticeMap(data['most_song_info']);
    return ColoredBox(
      color: const Color(0xff254876),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ColoredBox(
          color: const Color(0xffeff2f6),
          child: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(
              color: const Color(0xff152d49),
              fontSize: 14,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'SHARED LISTENING',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 16,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (count != null) _score('听歌曲数', '$count 首'),
                      if (duration != null)
                        _score(
                          '彼此陪伴',
                          '${minutes.toStringAsFixed(1).replaceFirst(RegExp(r"\.0$"), "")} min',
                        ),
                      PlatformAvatar(
                        url: PlatformSession.picture(data['userLogo']),
                        size: 34,
                      ),
                      PlatformAvatar(
                        url: PlatformSession.picture(data['toUserLogo']),
                        size: 34,
                      ),
                    ],
                  ),
                  if (rank.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    const Text(
                      '本次TOP3最爱',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final (index, song) in rank.indexed)
                      Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: Text(
                          '0${index + 1}  ${noticeText(song['name'])}  ·  ${noticeText(song['singer_name'])}',
                        ),
                      ),
                  ],
                  if (partner && favorite['name'] is String) ...[
                    const SizedBox(height: 22),
                    const Text(
                      '最常一起听的歌曲',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${noticeText(favorite['name'])} · ${noticeText(favorite['singer_name'])}',
                    ),
                  ],
                  if (data['conceptOfficial'] == true)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text('数据来自酷狗概念版'),
                    ),
                  if (data['conceptOfficial'] != true &&
                      mine.isNotEmpty &&
                      other.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text('$mine & $other 的听歌关系是'),
                    const SizedBox(height: 4),
                    Text(
                      relation,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _score(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Text(
        value,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
    ],
  );
}
