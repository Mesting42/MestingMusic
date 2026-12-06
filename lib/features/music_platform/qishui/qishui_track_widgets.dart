import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/music_feature_page.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../domain/platform_session.dart';
import '../guest_catalogue.dart';
import '../guest_platform.dart';
import '../music_platform_providers.dart';
import '../presentation/platform_feedback.dart';
import '../presentation/song_actions_sheet.dart';
import 'qishui_page_scope.dart';
import 'qishui_providers.dart';

class QishuiTrackTile extends ConsumerWidget {
  const QishuiTrackTile({
    required this.track,
    this.queue = const [],
    this.compact = false,
    this.onOpen,
    super.key,
  });
  final Track track;
  final List<Track> queue;
  final bool compact;
  final VoidCallback? onOpen;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    dense: compact,
    contentPadding: EdgeInsets.symmetric(
      horizontal: compact ? 6 : 24,
      vertical: compact ? 2 : 6,
    ),
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: TrackArtwork(
        track: track,
        width: compact ? 42 : 52,
        height: compact ? 42 : 52,
      ),
    ),
    title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(track.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: SongActionsButton(track: track),
    onTap:
        onOpen ??
        () async {
          final owner = ref.read(platformAccountProvider).value;
          final guest =
              ref.read(activeGuestPlatformProvider) == MusicPlatform.qishui;
          final music = ref.read(
            guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
          );
          try {
            await ref
                .read(audioHandlerProvider)
                .playSingleTrack(
                  track,
                  // A row selects one recording; its surrounding list is not an
                  // implicit replacement queue. Only the explicit Play All does so.
                  playbackContext: [track],
                  discardRecommendations: true,
                  isCurrent: () =>
                      context.mounted &&
                      music.current &&
                      (guest
                          ? ref.read(activeGuestPlatformProvider) ==
                                    MusicPlatform.qishui &&
                                !ref
                                    .read(guestPlatformProvider.notifier)
                                    .switching
                          : identical(
                              ref.read(platformAccountProvider).value,
                              owner,
                            )),
                );
          } on Object catch (e) {
            if (context.mounted) {
              showPlatformFailure(context, e);
            }
          }
        },
  );
}

class QishuiTrackPage extends ConsumerStatefulWidget {
  const QishuiTrackPage({required this.title, required this.load, super.key});
  final String title;
  final Future<List<Track>> Function(Future<void> abort) load;
  @override
  ConsumerState<QishuiTrackPage> createState() => _QishuiTrackPageState();
}

class _QishuiTrackPageState extends ConsumerState<QishuiTrackPage>
    with QishuiOwnedPage<QishuiTrackPage> {
  late Future<List<Track>> _tracks = widget.load(pageAbort);
  @override
  Widget build(BuildContext context) {
    if (!watchOwner()) return changedAccount();
    return MusicFeaturePage(
      title: widget.title,
      child: FutureBuilder<List<Track>>(
        future: _tracks,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return QishuiError(
              error: snapshot.error!,
              retry: () => setState(() {
                _tracks = widget.load(pageAbort);
              }),
            );
          }
          if (!snapshot.hasData) {
            return SingleChildScrollView(
              child: MusicSkeletonLoading(
                label: '正在加载歌曲',
                onRetry: () => setState(() => _tracks = widget.load(pageAbort)),
                child: const MusicSkeletonRows(count: 6),
              ),
            );
          }
          final tracks = snapshot.data!;
          if (tracks.isEmpty) return const Center(child: Text('暂无歌曲'));
          return ListView.builder(
            padding: EdgeInsets.only(
              bottom: BetaContentInsets.musicBottomOf(context),
            ),
            itemCount: tracks.length,
            itemBuilder: (context, i) =>
                QishuiTrackTile(track: tracks[i], queue: tracks),
          );
        },
      ),
    );
  }
}

class QishuiError extends StatelessWidget {
  const QishuiError({required this.error, required this.retry, super.key});
  final Object error;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: Text('$error')),
        const SizedBox(height: 20),
        BetaGlassButton(onPressed: retry, child: const Text('重试')),
      ],
    ),
  );
}
