import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/kugou_chat_content.dart';
import '../data/platform_explore.dart';
import '../platform_explore_providers.dart';
import '../domain/platform_session.dart';
import '../../../shared/widgets/track_artwork.dart';
import 'shared_playlist_chat_card.dart';
import '../domain/kugou_chat_song.dart';
import '../music_platform_providers.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../player/presentation/now_playing_page.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import 'kugou_chat_image_page.dart';
import 'platform_discovery_page.dart' show PlatformPublicPlaylistPage;
import 'platform_search_landing.dart' show PlatformExploreSongsPage;

/// One renderer is shared by live private chat and the recovered history view.
/// The wire codec stays independent from widget layout, account and transport.
class KugouChatMessageBody extends StatelessWidget {
  const KugouChatMessageBody({
    required this.text,
    this.image,
    this.song,
    this.style,
    this.preview = false,
    this.selectable = true,
    super.key,
  });

  final String text;
  final KugouChatImage? image;
  final KugouChatSong? song;
  final TextStyle? style;

  /// Inbox rows use the same typed content as a conversation without installing
  /// a selection gesture over the row's tap target or expanding its line height.
  final bool preview;
  // System cards are passive labels; private-chat text retains copy/selection.
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    if (song case final shared?) {
      return preview
          ? Text(
              '[分享歌曲] ${shared.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            )
          : _KugouChatSongCard(shared, style: style);
    }
    final media = image;
    if (media != null) {
      final maximum = preview ? 28.0 : (media.isExpression ? 132.0 : 180.0);
      final width = media.aspectRatio >= 1
          ? maximum
          : maximum * media.aspectRatio;
      final height = width / media.aspectRatio;
      final thumbnail = Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox(
          width: width,
          height: height,
          child: Image.network(
            media.uri.toString(),
            fit: BoxFit.contain,
            semanticLabel: media.label,
            // Keep Flutter's animated GIF/WebP codec; the artwork snapshot path
            // used for album covers deliberately retains only a single frame.
            errorBuilder: (_, _, _) =>
                Center(child: Text('${media.label}暂不可显示', style: style)),
          ),
        ),
      );
      // Inbox thumbnails belong to their conversation tile. The chat bubble
      // itself opens a separate route, preserving the message list beneath it.
      if (preview) return thumbnail;
      return Semantics(
        button: true,
        label: '查看${media.label}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.of(
              context,
            ).push(betaContentRoute<void>(KugouChatImagePage(media)));
          },
          child: thumbnail,
        ),
      );
    }
    // Kugou transports this resource as a public text link. Render the exact
    // catalogue ID as a card in Mesting, including messages from older builds.
    final link = RegExp(
      r'(?:^|\n)[ \t]*https://(?:www\.)?kugou\.com/songlist/gcid_([A-Za-z0-9_-]{1,128})/?(?:[?#][^\s]*)?[ \t\r]*(?=\n|$)',
    ).firstMatch(text);
    if (!preview && selectable && link != null) {
      final id = link.group(1)!;
      final title = text.substring(0, link.start).trim();
      final note = text.substring(link.end).trim();
      final name = title.isEmpty ? '酷狗歌单' : title;
      return SharedPlaylistChatCard(
        identity: (platform: MusicPlatform.kugou, id: id),
        title: name,
        note: note,
        style: style,
        onOpen: () => Navigator.of(context).push(
          betaContentRoute<void>(
            PlatformPublicPlaylistPage(id: id, name: name),
          ),
        ),
      );
    }
    if (!preview && selectable) {
      final ranking = RegExp(
        r'(?:^|\n)[ \t]*https://(?:www\.)?kugou\.com/yy/rank/home/1-([1-9][0-9]{0,19})\.html(?:[?#][^\s]*)?[ \t\r]*(?=\n|$)',
      ).firstMatch(text);
      if (ranking != null) {
        final id = ranking.group(1)!;
        final title = text.substring(0, ranking.start).trim();
        final note = text.substring(ranking.end).trim();
        return Consumer(
          builder: (context, ref, _) {
            final entries = ref
                .watch(platformExploreProvider(PlatformExploreKind.rank))
                .value;
            final item =
                entries?.where((entry) => entry.id == id).firstOrNull ??
                PlatformExploreItem(
                  id: id,
                  title: title.isEmpty ? '酷狗榜单' : title,
                  cover: '',
                  kind: PlatformExploreKind.rank,
                );
            return SharedPlaylistChatCard(
              identity: (platform: MusicPlatform.kugou, id: id),
              title: title.isEmpty ? item.title : title,
              label: '榜单',
              loadPlaylistCover: false,
              cover: item.cover,
              note: note,
              style: style,
              onOpen: () => Navigator.of(context).push(
                betaContentRoute<void>(PlatformExploreSongsPage(item: item)),
              ),
            );
          },
        );
      }
    }
    final runs = KugouChatContent.parseText(text);
    if (runs.every((run) => run.asset == null)) {
      if (preview) {
        return Text(
          text,
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      }
      return selectable
          ? SelectableText(text, style: style)
          : Text(text, style: style);
    }
    final emojiOnly = runs.every((run) => run.asset != null);
    final size = preview ? 20.0 : (emojiOnly ? 30.0 : 21.0);
    final content = Text.rich(
      TextSpan(
        children: [
          for (final run in runs)
            if (run.asset == null)
              TextSpan(text: run.text)
            else
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Image.asset(
                    run.asset!,
                    width: size,
                    height: size,
                    semanticLabel: '${run.emojiName}表情',
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
        ],
      ),
      style: style,
      maxLines: preview ? 1 : null,
      overflow: preview ? TextOverflow.ellipsis : TextOverflow.clip,
    );
    return preview || !selectable ? content : SelectionArea(child: content);
  }
}

class _KugouChatSongCard extends ConsumerStatefulWidget {
  const _KugouChatSongCard(this.song, {this.style});

  final KugouChatSong song;
  final TextStyle? style;

  @override
  ConsumerState<_KugouChatSongCard> createState() => _KugouChatSongCardState();
}

class _KugouChatSongCardState extends ConsumerState<_KugouChatSongCard> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    final owner = ref.read(platformAccountProvider).value;
    bool current() =>
        mounted && identical(ref.read(platformAccountProvider).value, owner);
    setState(() => _opening = true);
    try {
      final accepted = await playBetaSelection(
        context,
        ref,
        widget.song.track,
        stillCurrent: current,
      );
      if (accepted && mounted && current()) {
        await Navigator.of(
          context,
        ).push(betaContentRoute<void>(const NowPlayingPage()));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '打开歌曲 ${widget.song.title} ${widget.song.artist}',
    child: InkWell(
      onTap: _opening ? null : _open,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: TrackArtwork(
                key: const ValueKey('kugou-shared-song-cover'),
                track: widget.song.track,
                width: 50,
                height: 50,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.song.title, maxLines: 2, style: widget.style),
                  if (widget.song.artist.isNotEmpty)
                    Text(widget.song.artist, maxLines: 1, style: widget.style),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (_opening)
              const CupertinoActivityIndicator()
            else
              Icon(CupertinoIcons.play_circle, color: widget.style?.color),
          ],
        ),
      ),
    ),
  );
}
