import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/audio/music_equalizer.dart';
import 'package:mesting_music/features/music_platform/domain/membership_badge.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/data/playback_quality_catalog.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_options.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'release_103_audio_test.dart' show TestEqualizerBridge;

const account271 = PlatformSession(
  userId: '7',
  token: 'fixture',
  platform: MusicPlatform.netease,
);
final _now = DateTime(2026, 11, 16);
final _expiry = DateTime(2030, 12, 16).millisecondsSinceEpoch;
Map<String, dynamic> nativeMember271({
  int vip = 100,
  int svip = 0,
  String uid = '7',
}) => {
  'code': 200,
  'data': {
    'userId': int.parse(uid),
    'redVipLevel': 6,
    'associator': {'vipCode': vip, 'expireTime': _expiry, 'vipLevel': 1},
    'redplus': {'vipCode': svip, 'expireTime': _expiry},
    'musicPackage': null,
  },
};

class Account271 extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => account271;
  void replace(PlatformSession session) => state = AsyncData(session);
}

class MemberRepository271 extends NeteaseMusicRepository {
  MemberRepository271(this.payload)
    : super(
        NeteaseApi(
          MockClient((_) async => throw StateError('No live network')),
        ),
      );
  Map<String, dynamic> payload;
  Completer<Map<String, dynamic>>? pending;
  int reads = 0;
  @override
  Future<Map<String, dynamic>> currentMembership() async {
    reads++;
    return pending == null ? payload : pending!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native VIP has no rights field and uses growth level and exact expiry',
    () {
      final info = NeteaseMembershipInfo.parse(
        nativeMember271(),
        _now,
        accountId: '7',
      )!;
      expect(info.tier, MembershipBadgeTier.vip);
      expect(info.level, 6);
      expect(info.expiresAt!.millisecondsSinceEpoch, _expiry);
    },
  );
  test('active native SVIP wins over active VIP', () {
    expect(
      NeteaseMembershipInfo.parse(nativeMember271(svip: 300), _now)!.tier,
      MembershipBadgeTier.svip,
    );
  });
  for (final code in [210, 220, 230]) {
    test('music package $code remains a music package', () {
      final data = nativeMember271(vip: 0);
      (data['data'] as Map)['musicPackage'] = {
        'vipCode': code,
        'expireTime': _expiry,
      };
      expect(
        NeteaseMembershipInfo.parse(data, _now)!.tier,
        MembershipBadgeTier.musicPackage,
      );
    });
  }
  for (final failure in [
    'wrong-user',
    'api-error',
    'growth-only',
    'unknown-product',
    'missing-expiry',
    'malformed',
  ]) {
    test('unverified membership $failure stays unknown', () {
      final data = nativeMember271();
      final body = data['data'] as Map;
      switch (failure) {
        case 'wrong-user':
          body['userId'] = 8;
        case 'api-error':
          data['code'] = 500;
        case 'growth-only':
          data['data'] = {'redVipLevel': 7};
        case 'unknown-product':
          (body['associator'] as Map)['vipCode'] = 999;
        case 'missing-expiry':
          (body['associator'] as Map).remove('expireTime');
        case 'malformed':
          body['redplus'] = 'not-an-object';
          body['associator'] = null;
      }
      expect(NeteaseMembershipInfo.parse(data, _now, accountId: '7'), isNull);
    });
  }
  test('expired products and zero codes are confirmed inactive', () {
    final data = nativeMember271(svip: 300);
    final body = data['data'] as Map;
    (body['redplus'] as Map)['expireTime'] = _now.millisecondsSinceEpoch;
    (body['associator'] as Map)['expireTime'] = _now
        .subtract(const Duration(seconds: 1))
        .millisecondsSinceEpoch;
    expect(NeteaseMembershipInfo.parse(data, _now)!.tier, isNull);
    expect(
      NeteaseMembershipInfo.parse(nativeMember271(vip: 0), _now)!.tier,
      isNull,
    );
  });
  test(
    'client route sends current UID and fallback has the same owner',
    () async {
      final paths = <String>[];
      final uids = <Object?>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        return http.Response(
          jsonEncode(
            paths.length == 1 ? {'code': 200, 'data': {}} : nativeMember271(),
          ),
          200,
        );
      });
      addTearDown(client.close);
      final api =
          NeteaseApi(
            client,
            weapiEncoder: (value) {
              uids.add(value['userId']);
              return {'params': 'fixture', 'encSecKey': 'fixture'};
            },
          )..configure(
            const NeteaseSession(
              userId: '7',
              deviceId: 'fixture',
              cookies: {'MUSIC_U': 'synthetic'},
            ),
          );
      final info = await NeteaseMusicRepository(api).currentMembership();
      expect(
        NeteaseMembershipInfo.parse(info, _now)!.tier,
        MembershipBadgeTier.vip,
      );
      expect(paths.first, contains('music-vip-membership/client/vip/info'));
      expect(paths.last, contains('music-vip-membership/front/vip/info'));
      expect(uids.map((v) => '$v'), ['7', '7']);
    },
  );
  test(
    'unknown and failed official states never fall back to a local badge',
    () async {
      final repo = MemberRepository271({'code': 200, 'data': {}});
      final container = ProviderContainer(
        overrides: [
          platformAccountProvider.overrideWith(Account271.new),
          neteaseMusicRepositoryProvider.overrideWithValue(repo),
          neteaseLocalSvipProvider.overrideWith((_) => true),
        ],
      );
      addTearDown(container.dispose);
      await container.read(platformAccountProvider.future);
      expect(container.read(membershipPresentationTierProvider), isNull);
      await expectLater(
        container.read(officialMembershipBadgeProvider.future),
        throwsA(anything),
      );
      expect(container.read(membershipPresentationTierProvider), isNull);
      repo.payload = nativeMember271(vip: 0);
      container.invalidate(neteaseOfficialMembershipProvider);
      await container.read(officialMembershipBadgeProvider.future);
      expect(
        container.read(membershipPresentationTierProvider),
        MembershipBadgeTier.supreme,
      );
      repo.payload = nativeMember271();
      container.invalidate(neteaseOfficialMembershipProvider);
      await container.read(officialMembershipBadgeProvider.future);
      expect(
        container.read(membershipPresentationTierProvider),
        MembershipBadgeTier.vip,
      );
    },
  );
  test('a late preceding account response cannot own the new badge', () async {
    final repo = MemberRepository271(nativeMember271())
      ..pending = Completer<Map<String, dynamic>>();
    final container = ProviderContainer(
      overrides: [
        platformAccountProvider.overrideWith(Account271.new),
        neteaseMusicRepositoryProvider.overrideWithValue(repo),
        neteaseLocalSvipProvider.overrideWith((_) => true),
      ],
    );
    addTearDown(container.dispose);
    await container.read(platformAccountProvider.future);
    final old = container.read(officialMembershipBadgeProvider.future);
    // Riverpod cancels the preceding provider future on an account change.
    // Assert the replacement state, rather than awaiting a cancelled future.
    old.ignore();
    await Future<void>.delayed(Duration.zero);
    (container.read(platformAccountProvider.notifier) as Account271).replace(
      const PlatformSession(
        userId: '8',
        token: 'next',
        platform: MusicPlatform.netease,
      ),
    );
    repo.pending!.complete(nativeMember271());
    await expectLater(
      container.read(officialMembershipBadgeProvider.future),
      throwsA(anything),
    );
    expect(container.read(membershipPresentationTierProvider), isNull);
  });
  test(
    'legacy EQ selection migrates its label while preserving the curve',
    () async {
      SharedPreferences.setMockInitialValues({
        musicEqualizerPreferenceKey: jsonEncode({
          'enabled': true,
          'effectId': 'netease-official:acg',
          'effectName': '网易云官方 · ACG',
          'curveFrequencies': [32000, 64000],
          'curveLevels': [4, 6.19],
        }),
      });
      final equalizer = MusicEqualizerController(
        bridge: TestEqualizerBridge(),
        preferences: await SharedPreferences.getInstance(),
        sessions: const Stream.empty(),
        migrateNeteasePresets: true,
      );
      addTearDown(equalizer.dispose);
      expect(equalizer.state.effectId, 'netease-eq:acg');
      expect(equalizer.state.effectName, '本地均衡 · ACG');
      expect(equalizer.state.curveLevels, [4, 6.19]);
      expect(equalizer.state.enabled, isTrue);
    },
  );
  test(
    'supported locked tiers remain candidates without becoming playable',
    () {
      const track = Track(
        id: 'netease_7',
        title: 'Song',
        artist: '',
        album: '',
        duration: Duration(minutes: 3),
        audioAsset: 'https://fixture.invalid/song',
        coverAsset: '',
        lyricsAsset: '',
        source: TrackSource.netease,
      );
      final qualities = VerifiedPlaybackQualities(
        track,
        {PlatformAudioQuality.high: track},
        current: () => true,
        candidates: {
          PlatformAudioQuality.high,
          PlatformAudioQuality.lossless,
          PlatformAudioQuality.hiRes,
        },
      );
      expect(qualities.candidates.length, 3);
      expect(
        qualities.values.containsKey(PlatformAudioQuality.lossless),
        isFalse,
      );
    },
  );
  test('resource qualities must belong to the requested recording', () async {
    var returnedId = 8;
    final client = MockClient(
      (request) async => http.Response(
        jsonEncode({
          'code': 200,
          'songs': [
            {
              'id': returnedId,
              'h': {'size': 1000},
              'sq': {'size': 2000},
              'hr': {'size': 3000},
            },
          ],
        }),
        200,
      ),
    );
    addTearDown(client.close);
    final api = NeteaseApi(client)
      ..configure(
        const NeteaseSession(
          userId: '7',
          deviceId: 'fixture',
          cookies: {'MUSIC_U': 'synthetic'},
        ),
      );
    final repo = NeteaseMusicRepository(api);
    await expectLater(repo.qualities('netease_7'), throwsA(anything));
    returnedId = 7;
    expect(await repo.qualities('netease_7'), {
      PlatformAudioQuality.standard,
      PlatformAudioQuality.high,
      PlatformAudioQuality.lossless,
      PlatformAudioQuality.hiRes,
    });
  });
}
