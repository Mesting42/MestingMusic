import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/cache/browse_response_cache.dart';
import 'package:mesting_music/features/downloads/audio_download_storage.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/settings/data/music_storage_report.dart';
// The path_provider contract exposes this interface for overriding host paths.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deterministic_audio_player.dart';
import 'support/test_tracks.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => '$root/app';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
  @override
  Future<String?> getTemporaryPath() async => '$root/cache';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cache cleanup updates byte totals without re-querying downloaded documents',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mesting-storage191-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(directory.path);
      addTearDown(() => PathProviderPlatform.instance = originalPaths);
      SharedPreferences.setMockInitialValues({});
      const owner = 'kugou:test';
      const uri = 'content://fixture/audio';
      final audio = MestingAudioHandler(
        tracks: [],
        player: DeterministicAudioPlayer(),
      );
      addTearDown(audio.debugDispose);
      final manager = AudioDownloadManager(
        client: MockClient((_) async => http.Response('offline fixture', 500)),
        resolve: (_) async => throw StateError('unexpected download request'),
        publish: (_, _, _, _) async =>
            throw StateError('unexpected publish request'),
        currentOwner: () => owner,
        directory: () async => directory,
        persist: (_) async {},
        restored: [
          AudioDownloadTask(
            id: 'fixture',
            owner: owner,
            track: testTracks.first,
            uri: uri,
            phase: AudioDownloadPhase.completed,
          ),
        ],
      );
      addTearDown(manager.dispose);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var documentReads = 0;
      messenger.setMockMethodCallHandler(AudioDownloadStorage.channel, (
        call,
      ) async {
        if (call.method == 'downloadSizes') {
          documentReads++;
          return {uri: 500};
        }
        return {'total': 10000, 'available': 2500};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          AudioDownloadStorage.channel,
          null,
        ),
      );
      final file = File(
        '${directory.path}/app/${BrowseResponseCache.directoryName}/${'a' * 64}_${'b' * 64}.json',
      );
      await file.parent.create(recursive: true);
      await file.writeAsBytes(List.filled(160, 0));

      final storage = MusicStorageService(manager, audio, () => owner);
      final before = await storage.report(owner);
      expect(before.downloads, 500);
      expect(before.network, 160);
      final snapshot = MusicStorageSnapshot(
        await SharedPreferences.getInstance(),
      );
      await snapshot.save(owner, before);
      expect(snapshot.read(owner), before);
      expect(snapshot.read('kugou:someone-else'), isNull);

      await storage.clearNetwork();
      final after = await storage.report(
        owner,
        previous: before,
        changed: const {MusicStorageCategory.network},
      );
      expect(after.downloads, 500);
      expect(await file.exists(), isFalse);
      expect(after.network, lessThan(before.network));
      expect(documentReads, 1);
      await snapshot.save(owner, after);
      expect(snapshot.read(owner), after);
    },
  );
}
