import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/models/music_picker_results.dart';
import '../../shared/models/track.dart';
import '../music_platform/domain/platform_audio_quality.dart';

final downloadPickerResultsProvider =
    Provider<MusicPickerResults<Set<PlatformAudioQuality>>>(
      (_) => MusicPickerResults(),
    );

/// Include the entire batch because its options are the intersection.
Object downloadPickerKey(
  List<Track> tracks,
  Object? accountScope, {
  required bool official,
}) {
  final ids = tracks.map((track) => track.id).toSet().toList()..sort();
  return (accountScope, official, ids.join('|'));
}
