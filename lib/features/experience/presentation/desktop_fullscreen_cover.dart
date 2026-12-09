import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/persistence/app_preferences.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';

final desktopFullscreenCoverProvider =
    NotifierProvider<DesktopFullscreenCoverController, bool>(
      DesktopFullscreenCoverController.new,
    );

class DesktopFullscreenCoverController extends Notifier<bool> {
  static const _key = 'desktop.player.fullscreenCover';

  @override
  bool build() => ref.watch(sharedPreferencesProvider).getBool(_key) ?? false;

  Future<void> toggle() async {
    final next = !state;
    final preferences = ref.read(sharedPreferencesProvider);
    if (await preferences.setBool(_key, next) && ref.mounted) state = next;
  }
}

/// Keep the entire image in the window. Transparent margins expose the
/// player's existing album wash, which is derived from the same recording.
class DesktopFullscreenCover extends StatelessWidget {
  const DesktopFullscreenCover({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: TrackArtwork(
        track: track,
        fit: BoxFit.contain,
        decodedFrameBuilder: (context, image) => RawImage(
          image: image,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      ),
    ),
  );
}
