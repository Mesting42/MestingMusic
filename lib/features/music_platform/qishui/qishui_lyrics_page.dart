import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../experience/presentation/beta_now_playing_page.dart';
import 'qishui_playback_notice.dart';
import 'qishui_player_navigation.dart';

/// Use the same lyrics presentation and controls as the main player. Soda's
/// retained Music tab owns the return to its cover and the Android back entry.
class QishuiLyricsPage extends ConsumerWidget {
  const QishuiLyricsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => BetaNowPlayingPage(
    key: const ValueKey('qishui-inline-lyrics'),
    lyricsInitially: true,
    onEmbeddedDismiss: ref.read(qishuiMusicLyricsProvider.notifier).showCover,
    detailNotice:
        ref.watch(currentTrackProvider.select((track) => track.isPreview))
        ? const QishuiPlaybackNotice(preview: true)
        : null,
  );
}
