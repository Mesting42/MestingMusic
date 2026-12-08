import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// The application's image_picker dependency owns this platform boundary.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/downloads/downloaded_playback.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_private_message.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_image_page.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_message_body.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_song_picker.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'package:mesting_music/features/themes/theme_pack/bikini_chat.dart';
import 'package:mesting_music/features/themes/theme_pack/bikini_character_badge.dart';
import 'package:mesting_music/features/themes/theme_pack/theme_pack.dart';

import 'support/release_152_qa.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-only');
const _peer = KugouContact(id: '50001', name: '测试听友', relation: 3);
const _hash = '0123456789abcdef0123456789abcdef';
const _song = Track(
  id: 'kugou_$_hash',
  title: '选中的歌曲',
  artist: '测试歌手',
  album: '',
  duration: Duration(minutes: 3),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.kugou,
  platformSongId: '98765',
);

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => _owner;
  void replace(PlatformSession value) => state = AsyncData(value);
}

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12345');
}

class _Picker extends ImagePickerPlatform {
  _Picker(this.path);
  final String? path;
  ImageSource? selectedSource;
  ImagePickerOptions? selectedOptions;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    selectedSource = source;
    selectedOptions = options;
    return path == null ? null : XFile(path!);
  }
}

class _Social extends KugouSocialRepository {
  _Social(super.api);
  final rows = <KugouNoticeChatMessage>[];
  final sentSongs = <Track>[];
  final sentPhotos = <KugouChatImage>[];

  // Profile reads are independent of the image-upload transport under test.
  @override
  Future<KugouSocialProfile> profile(
    PlatformSession owner,
    String userId,
  ) async => const KugouSocialProfile(_peer, {});

  @override
  Future<NoticeTarget> conversation(
    PlatformSession owner,
    KugouContact user, {
    NoticeTarget? existing,
  }) async => NoticeTarget(
    kind: NoticeTargetKind.conversation,
    id: _peer.id,
    name: _peer.name,
    tag: NoticeTarget.kugouConversationTag(owner.userId, _peer.id),
  );

  @override
  Future<KugouContact> conversationIdentity(
    PlatformSession owner,
    String peerId,
  ) async => _peer;

  @override
  Future<List<KugouNoticeChatMessage>> chat(
    PlatformSession owner,
    NoticeTarget target, {
    String before = '',
  }) async => rows;

  @override
  Future<String> sendSong(
    PlatformSession owner,
    NoticeTarget target,
    Track track,
  ) async {
    sentSongs.add(track);
    return '90001';
  }

  @override
  Future<String> sendImage(
    PlatformSession owner,
    NoticeTarget target,
    KugouChatImage image,
  ) async {
    sentPhotos.add(image);
    return '90002';
  }
}

class _NoDownloads implements DownloadedPlaybackResolver {
  @override
  Future<bool> contains(Track requested, {bool Function()? current}) async =>
      false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Record the normal player boundary and return a handled playback failure.
/// This avoids constructing the unrelated full player route in a chat test.
class _Playback implements MestingAudioHandler {
  Track? selected;
  @override
  int get transportRevision => 0;
  @override
  Future<void> playSingleTrack(
    Track track, {
    bool autoplay = true,
    bool fromHistory = false,
    Iterable<Track>? playbackContext,
    bool preservePendingAdvance = false,
    Track? returnToUpcoming,
    bool replaceUpcoming = false,
    bool discardRecommendations = false,
    bool automaticAdvance = false,
    bool Function()? isCurrent,
  }) async {
    selected = track;
    throw const MusicPlatformException('测试播放入口已收到歌曲');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response _ok(Map<String, Object?> value) => http.Response(
  jsonEncode({'status': 1, 'data': value}),
  200,
  headers: {'content-type': 'application/json'},
);

Future<
  ({ProviderContainer container, _Social social, List<http.Request> uploads})
>
_mount(
  WidgetTester tester, {
  List<KugouNoticeChatMessage> rows = const [],
  bool bikini = false,
  _Playback? playback,
  Completer<http.Response>? pendingSearch,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final uploads = <http.Request>[];
  late ProviderContainer container;
  final official = KugouSocialApi(
    KugouOfficialApi(
      client: MockClient((request) async {
        uploads.add(request);
        return request.method == 'GET'
            ? _ok({'authorization': 'synthetic-grant'})
            : _ok({
                'x-bss-bucket': 'imagemsg',
                'x-bss-filename': 'portrait.png',
              });
      }),
      currentIdentity: () => container.read(platformAccountProvider).value,
      device: () async => const {
        'mid': 'fixture',
        'uuid': 'fixture',
        'dfid': 'fixture',
      },
    ),
  );
  final social = _Social(official)..rows.addAll(rows);
  final api = MusicPlatformApi(
    server: _Server(),
    client: MockClient((request) async {
      expect(request.url.path, '/search');
      if (pendingSearch != null) return pendingSearch.future;
      return _ok({
        'total': 1,
        'lists': [
          {
            'hash': _hash,
            'songname': _song.title,
            'singername': _song.artist,
            'duration': 180,
            'mixsongid': '98765',
          },
        ],
      });
    }),
  )..session = _owner;
  final store = KugouMessageCenterStore(
    owner: _owner,
    isCurrent: () => true,
    cacheFile: () async => null,
    pull: (_) async => const KugouConversationHistoryPage(
      cursor: '',
      syncToken: '',
      isEnd: true,
      messages: [],
    ),
  );
  container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      platformAccountProvider.overrideWith(_Account.new),
      kugouSocialRepositoryProvider.overrideWithValue(social),
      musicPlatformApiProvider.overrideWithValue(api),
      kugouMessageCenterStoreProvider(_owner.ownerId).overrideWithValue(store),
      if (playback != null) ...[
        audioHandlerProvider.overrideWithValue(playback),
        kugouFriendListenControllerProvider.overrideWithValue(null),
        downloadedPlaybackResolverProvider.overrideWithValue(_NoDownloads()),
      ],
    ],
  );
  await container.read(platformAccountProvider.future);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    store.dispose();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: bikini
            ? applyAppThemePack(theme152(true), AppThemePack.bikiniBottom)
            : theme152(true),
        home: const KugouPrivateChat(_owner, _peer),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, social: social, uploads: uploads);
}

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byTooltip('更多消息'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initialize151QA);

  testWidgets(
    'Kugou shares the themed timeline and retains only the header mascot',
    (tester) async {
      final rows = parseKugouNoticeHistory({
        'status': 1,
        'list': [
          {
            'msgid': '80001',
            'uid': _peer.id,
            'addtime': 1794900000,
            'message': KugouPrivateMessage.text('好友消息', nickname: _peer.name),
          },
          {
            'msgid': '80002',
            'uid': _owner.userId,
            'addtime': 1794900600,
            'message': KugouPrivateMessage.text('我的回复', nickname: '测试账号'),
          },
        ],
      });
      await _mount(tester, rows: rows, bikini: true);

      expect(find.byType(BikiniChatBackdrop), findsOneWidget);
      expect(find.byType(BikiniChatTimestamp), findsNWidgets(2));
      final bubbles = tester.widgetList<BikiniChatBubble>(
        find.byType(BikiniChatBubble),
      );
      expect(
        bubbles.map((bubble) => bubble.mine),
        unorderedEquals([true, false]),
      );
      final mascot = tester.widget<BikiniCharacterBadge>(
        find.byType(BikiniCharacterBadge),
      );
      expect(mascot.character, BikiniCharacter.squidward);
      expect(find.text('发私信'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'normal private chat exposes photo and song actions and picker cancel sends nothing',
    (tester) async {
      final original = ImagePickerPlatform.instance;
      final picker = _Picker(null);
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = original);
      final host = await _mount(tester);
      await _openMore(tester);
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('分享歌曲'), findsOneWidget);
      expect(find.text('K歌作品'), findsNothing);
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      expect(picker.selectedSource, ImageSource.gallery);
      expect(host.social.sentPhotos, isEmpty);
      expect(host.uploads, isEmpty);
      expect(find.byTooltip('更多消息').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'song search selection sends the chosen song and shows its accepted card',
    (tester) async {
      final host = await _mount(tester);
      await _openMore(tester);
      await tester.tap(find.text('分享歌曲'));
      await tester.pumpAndSettle();
      expect(find.byType(KugouChatSongPicker), findsOneWidget);
      expect(find.text('云音乐歌单'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '测试歌手');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.tap(find.text(_song.title));
      await tester.pumpAndSettle();
      expect(host.social.sentSongs.single.id, _song.id);
      expect(find.byType(KugouChatSongPicker), findsNothing);
      expect(find.text(_song.title), findsOneWidget);
      expect(find.text(_song.artist), findsOneWidget);
    },
  );

  testWidgets(
    'gallery image is decoded, uploaded, submitted and opens full screen',
    (tester) async {
      final original = ImagePickerPlatform.instance;
      final picker = _Picker(
        File('test/fixtures/chat-portrait.png').absolute.path,
      );
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = original);
      final host = await _mount(tester);
      await _openMore(tester);
      await tester.tap(find.text('图片'));
      // File I/O and native image decoding advance outside the fake clock.
      for (
        var attempt = 0;
        attempt < 60 && host.social.sentPhotos.isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(picker.selectedOptions!.maxWidth, 2048);
      expect(picker.selectedOptions!.imageQuality, 88);
      expect(host.uploads, hasLength(2));
      final image = host.social.sentPhotos.single;
      expect(image.width, greaterThan(0));
      expect(image.height, greaterThan(image.width));
      await tester.tap(find.byType(KugouChatMessageBody).last);
      await tester.pumpAndSettle();
      expect(find.byType(KugouChatImagePage), findsOneWidget);
    },
  );

  testWidgets(
    'received card retains its song identity at the usual playback boundary',
    (tester) async {
      final playback = _Playback();
      final rows = parseKugouNoticeHistory({
        'status': 1,
        'list': [
          {
            'msgid': '80001',
            'uid': _peer.id,
            'addtime': 1794900000,
            'message': KugouPrivateMessage.song(_song, nickname: _peer.name),
          },
        ],
      });
      await _mount(tester, rows: rows, playback: playback);
      expect(find.text(_song.title), findsOneWidget);
      await tester.tap(find.text(_song.title));
      await tester.pumpAndSettle();
      expect(playback.selected!.id, _song.id);
      expect(playback.selected!.platformSongId, _song.platformSongId);
      expect(playback.selected!.duration, _song.duration);
    },
  );

  testWidgets(
    'a pending song search retires when the signed-in account changes',
    (tester) async {
      final pending = Completer<http.Response>();
      final host = await _mount(tester, pendingSearch: pending);
      await _openMore(tester);
      await tester.tap(find.text('分享歌曲'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '测试歌手');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      (host.container.read(platformAccountProvider.notifier) as _Account)
          .replace(
            const PlatformSession(userId: '99999', token: 'replacement-only'),
          );
      pending.complete(
        _ok({
          'total': 1,
          'lists': [
            {
              'hash': _hash,
              'songname': _song.title,
              'singername': _song.artist,
            },
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('酷狗账号已变化，请重新选择'), findsOneWidget);
      expect(find.text(_song.title), findsNothing);
      expect(host.social.sentSongs, isEmpty);
    },
  );
}
