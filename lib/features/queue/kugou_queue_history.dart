import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/persistence/app_preferences.dart';
import '../../shared/models/track.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/music_platform_providers.dart';

typedef KugouQueueCollection = ({String id, String title, String cover});

class KugouQueueHistoryEntry {
  const KugouQueueHistoryEntry({
    required this.collection,
    required this.tracks,
    required this.currentId,
  });

  final KugouQueueCollection? collection;
  final List<Track> tracks;
  final String currentId;

  Track get current =>
      tracks.where((track) => track.id == currentId).firstOrNull ??
      tracks.first;
  String get title => collection?.title ?? '播放队列';
  String get cover => collection?.cover ?? current.coverAsset;

  bool matches(KugouQueueHistoryEntry other) {
    final id = collection?.id;
    if (id != null || other.collection != null) {
      return id != null && id == other.collection?.id;
    }
    return tracks.length == other.tracks.length &&
        Iterable<int>.generate(
          tracks.length,
        ).every((index) => tracks[index].id == other.tracks[index].id);
  }

  Map<String, Object?> toJson() => {
    if (collection case final value?) ...{
      'collectionId': value.id,
      'title': value.title,
      'cover': value.cover,
    },
    'currentId': currentId,
    'tracks': tracks.map(_trackMetadata).toList(growable: false),
  };

  /// Saved queues contain catalog identifiers and public artwork. Streams and
  /// login credentials are resolved again through the ordinary playback path.
  static Map<String, Object?> _trackMetadata(Track track) => {
    'id': track.id,
    'title': track.title,
    'artist': track.artist,
    'album': track.album,
    'coverAsset': track.coverAsset,
    'durationMs': track.duration.inMilliseconds,
    'source': track.source.name,
    'provider': track.provider,
    'platformSongId': track.platformSongId,
    'lyricsAsset': '',
    'audioAsset': 'mesting-platform://kugou/${track.id}',
  };

  static KugouQueueHistoryEntry? fromJson(String raw) {
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final tracks = (json['tracks'] as List<Object?>)
          .map((row) => Track.fromJson(row as Map<String, Object?>))
          .toList(growable: false);
      if (tracks.isEmpty || tracks.any((row) => !_isCatalogTrack(row))) {
        return null;
      }
      final collectionId = json['collectionId'];
      return KugouQueueHistoryEntry(
        collection: collectionId is String
            ? (
                id: collectionId,
                title: json['title'] as String,
                cover: json['cover'] as String,
              )
            : null,
        tracks: tracks,
        currentId: json['currentId'] as String,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

bool _isCatalogTrack(Track track) =>
    track.source == TrackSource.kugou &&
    RegExp(r'^kugou_[a-fA-F0-9]{32}$').hasMatch(track.id);

final kugouQueueHistoryProvider =
    NotifierProvider<KugouQueueHistory, List<KugouQueueHistoryEntry>>(
      KugouQueueHistory.new,
    );

/// Official single tracks use the account cloud API. The queue snapshots
/// stored here originate only from a confirmed Mesting playlist selection.
class KugouQueueHistory extends Notifier<List<KugouQueueHistoryEntry>> {
  PlatformSession? _owner;
  late SharedPreferences _preferences;
  KugouQueueHistoryEntry? _active;

  String? get _key =>
      _owner == null ? null : 'kugou.queue-history.${_owner!.userId}';

  @override
  List<KugouQueueHistoryEntry> build() {
    _owner = ref.watch(platformAccountProvider.select((state) => state.value));
    if (_owner?.platform != MusicPlatform.kugou) _owner = null;
    _active = null;
    final key = _key;
    if (key == null) return const [];
    _preferences = ref.watch(sharedPreferencesProvider);
    ref.listen(currentMediaItemProvider, (before, after) {
      final active = _active;
      final selected = after.value?.id;
      if (active == null || selected == null || active.currentId == selected) {
        return;
      }
      final handler = ref.read(audioHandlerProvider);
      if (!active.tracks.any((track) => track.id == selected) ||
          !handler.upcomingQueue.every(
            (item) => active.tracks.any((track) => track.id == item.id),
          )) {
        _active = null;
        return;
      }
      save(active.tracks, selected, collection: active.collection);
    });
    return (_preferences.getStringList(key) ?? const <String>[])
        .map(KugouQueueHistoryEntry.fromJson)
        .whereType<KugouQueueHistoryEntry>()
        .toList(growable: false);
  }

  void save(
    List<Track> tracks,
    String currentId, {
    KugouQueueCollection? collection,
  }) {
    if (_key == null ||
        tracks.isEmpty ||
        tracks.any((track) => !_isCatalogTrack(track)) ||
        !tracks.any((track) => track.id == currentId)) {
      _active = null;
      return;
    }
    final entry = KugouQueueHistoryEntry(
      collection: collection,
      tracks: List.unmodifiable(tracks),
      currentId: currentId,
    );
    _active = entry;
    _persist([entry, ...state.where((old) => !entry.matches(old))]);
  }

  void remove(KugouQueueHistoryEntry entry) {
    if (_active?.matches(entry) == true) _active = null;
    _persist(state.where((old) => !entry.matches(old)));
  }

  void _persist(Iterable<KugouQueueHistoryEntry> entries) {
    final key = _key;
    if (key == null) return;
    state = List.unmodifiable(entries.take(30));
    // SharedPreferences updates its in-process snapshot synchronously. A
    // local persistence failure must not roll back accepted audio playback.
    _preferences.setStringList(key, [
      for (final entry in state) jsonEncode(entry.toJson()),
    ]).ignore();
  }
}
