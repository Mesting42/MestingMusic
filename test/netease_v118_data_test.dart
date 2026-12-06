import 'netease_v114_workflows_test.dart' show eapiBody;
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_quality_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:mesting_music/core/audio/android_vivid_playback.dart';
import 'package:mesting_music/shared/models/audio_origin.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_menu_item.dart';
import 'package:mesting_music/features/downloads/audio_download_storage.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/domain/membership_badge.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_media_uri.dart';
import 'package:mesting_music/features/music_platform/netease/netease_account_overview.dart';
import 'package:mesting_music/features/music_platform/netease/netease_profile_status.dart';
import 'package:mesting_music/features/music_platform/netease/netease_user_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/shared/utils/media_uri.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_content.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_full_repository.dart';
import 'netease_v112_fallback_download_test.dart' show recording;
import 'netease_v115_sources_test.dart' show SourceFixture, TestAccount;
import 'support/deterministic_audio_player.dart';
import 'support/release_151_qa.dart'
    show initialize151QA, capture151Builder, shot151, theme151;
import 'support/test_tracks.dart';

import 'netease_full_workflows_test.dart' show endpoint;

const session = NeteaseSession(
  userId: '7',
  cookies: {'MUSIC_U': 'fixture-only'},
  deviceId: 'fixture',
);
http.Response response(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
NeteaseMusicRepository repository(
  http.Client client, {
  Future<bool> Function()? supportsVivid,
}) => NeteaseMusicRepository(
  NeteaseApi(client)..configure(session),
  supportsVivid: supportsVivid,
);

class _PendingQualityAudio extends MestingAudioHandler {
  _PendingQualityAudio()
    : super(tracks: [], player: DeterministicAudioPlayer());
  final pending = Completer<bool>();
  @override
  Future<bool> refreshCurrentSource() => pending.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'status choices read supported values and confirm account writes by readback',
    () async {
      const preset = {
        'type': 9,
        'content': '最近在听歌',
        'iconUrl': 'https://p1.music.126.net/example.png',
        'actionUrl': 'https://music.163.com/song?id=77',
      };
      final calls = <String>[];
      final music = repository(
        MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/social/user/status/support')) {
            calls.add('support');
            return response({
              'code': 200,
              'data': {
                'statuses': [
                  preset,
                  {'content': '缺类型'},
                ],
              },
            });
          }
          if (path.endsWith('/social/user/status/edit')) {
            calls.add('edit');
            expect(jsonDecode(eapiBody(request)['content'] as String), preset);
            return response({'code': 200});
          }
          expect(path, endsWith('/social/user/status'));
          calls.add('read');
          expect('${eapiBody(request)['visitorId']}', '7');
          return response({'code': 200, 'data': preset});
        }),
      );
      final statuses = NeteaseProfileStatusRepository(music);
      final choices = await statuses.supported();
      expect(choices, hasLength(1));
      expect(choices.single.listening, isTrue);
      expect(choices.single.icon, preset['iconUrl']);
      await expectLater(
        statuses.select('8', choices.single),
        throwsA(isA<MusicPlatformException>()),
      );
      expect(calls, ['support']);
      expect((await statuses.select('7', choices.single))?.title, '最近在听歌');
      expect(calls, ['support', 'edit', 'read']);
    },
  );

  test(
    'accepted status writes are never repeated during a stale readback',
    () async {
      const choice = NeteaseProfileStatus(
        9,
        '在听：测试歌曲',
        null,
        'https://music.163.com/song?id=77',
      );
      var writes = 0;
      var reads = 0;
      final statuses = NeteaseProfileStatusRepository(
        repository(
          MockClient((request) async {
            if (request.url.path.endsWith('/edit')) {
              writes++;
              return response({'code': 200});
            }
            reads++;
            return response({
              'code': 200,
              'data': {
                'type': '9',
                'content': '正在听 测试歌曲',
                'actionUrl':
                    'https://music.163.com/song?id=${reads == 1 ? 76 : 77}',
              },
            });
          }),
        ),
      );
      expect((await statuses.select('7', choice))?.title, '正在听 测试歌曲');
      expect((writes, reads), (1, 2));
    },
  );

  test('an accepted status without readback remains unresolved', () async {
    var writes = 0;
    var reads = 0;
    final statuses = NeteaseProfileStatusRepository(
      repository(
        MockClient((request) async {
          if (request.url.path.endsWith('/edit')) {
            writes++;
            return response({'code': 200});
          }
          reads++;
          return response({'code': 200, 'data': null});
        }),
      ),
    );
    expect(
      await statuses.select(
        '7',
        const NeteaseProfileStatus(14, '加油', null, null),
      ),
      isNull,
    );
    expect((writes, reads), (1, 4));
  });

  testWidgets(
    'status centers its two columns and returns to its original trigger',
    (tester) async {
      await tester.runAsync(initialize151QA);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const first = {
        'type': 13,
        'content': '找人一起听',
        'iconUrl': 'https://p1.music.126.net/official-status.png',
      };
      final supported = Completer<http.Response>();
      final confirmation = Completer<http.Response>();
      var writes = 0;
      var supportReads = 0;
      final visibleStatus = ValueNotifier(true);
      addTearDown(visibleStatus.dispose);
      var readsAfterWrite = 0;
      final music = repository(
        MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/support')) {
            supportReads++;
            if (supportReads == 1) return supported.future;
            if (supportReads == 2) {
              return response({
                'code': 200,
                'data': [
                  {'type': 11, 'content': '在听'},
                ],
              });
            }
            if (supportReads == 3) return response({'code': 503});
            return response({
              'code': 200,
              'data': [
                {'type': 11, 'content': '在听'},
                {'type': 14, 'content': '加油'},
              ],
            });
          }
          if (path.endsWith('/edit')) {
            writes++;
            return response({'code': 200});
          }
          if (writes > 0 && ++readsAfterWrite >= 2) return confirmation.future;
          return response({'code': 200, 'data': null});
        }),
      );
      const trigger = ValueKey('netease-own-status');
      const menu = ValueKey('netease-status-menu');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWith(TestAccount.new),
            currentTrackProvider.overrideWithValue(testTracks.first),
            neteaseProfileStatusRepositoryProvider.overrideWithValue(
              NeteaseProfileStatusRepository(music),
            ),
          ],
          child: MaterialApp(
            theme: theme151(false),
            builder: (_, child) => capture151Builder(
              GlassRenderingModeScope(
                mode: GlassRenderingMode.fullGlass,
                child: child!,
              ),
            ),
            home: Consumer(
              builder: (context, ref, _) {
                final account = ref.watch(platformAccountProvider).value;
                return Scaffold(
                  body: Align(
                    alignment: const Alignment(-.72, -.65),
                    child: account == null
                        ? null
                        : ValueListenableBuilder<bool>(
                            valueListenable: visibleStatus,
                            builder: (_, visible, _) => visible
                                ? NeteaseOwnStatusChip(account: account)
                                : const SizedBox.shrink(),
                          ),
                  ),
                  bottomNavigationBar: const SizedBox(height: 100),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final anchor = tester.getRect(find.byKey(trigger));
      expect(supportReads, 1, reason: 'prewarm from the visible profile');
      await tester.tap(find.byKey(trigger));
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.text('正在读取状态…'), findsOneWidget);
      expect(find.byKey(menu), findsNothing);
      expect(find.byType(BetaLiquidMenu), findsNothing);
      supported.complete(
        response({
          'code': 200,
          'data': [
            first,
            {'type': 14, 'content': '加油'},
            {'type': 12, 'content': '做公益'},
            {'type': 11, 'content': '在听'},
            {'type': 15, 'content': '等春天'},
            for (var i = 1; i <= 30; i++)
              {'type': 100 + i, 'content': '测试状态 $i'},
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(menu), findsOneWidget);
      final liquid = tester.widget<BetaLiquidMenu>(find.byType(BetaLiquidMenu));
      expect(liquid.motion, same(BetaMenuMotion.standard));
      expect(liquid.boundMotionToContent, isTrue);
      expect(liquid.continuousOutline, isTrue);
      expect(liquid.matchFullGlassMotion, isTrue);
      expect(liquid.sourceCastsShadow, isTrue);
      expect(liquid.sourceForeground, isNotNull);
      expect(liquid.layout.anchor.center, anchor.center);
      expect(find.byType(BottomSheet), findsNothing);
      final loadedBounds = tester.getRect(find.byKey(menu));
      expect(loadedBounds.center.dx, closeTo(195, 1));
      expect(loadedBounds.top, closeTo(anchor.top, 1));
      expect(loadedBounds.left, greaterThanOrEqualTo(12));
      expect(loadedBounds.right, lessThanOrEqualTo(390 - 12));
      expect(loadedBounds.height, greaterThan(168));
      expect(loadedBounds.height, lessThanOrEqualTo(844 * .55));
      expect(loadedBounds.bottom, lessThanOrEqualTo(844 - 12));
      Rect option(String title) => tester.getRect(
        find.ancestor(
          of: find.text(title),
          matching: find.byType(BetaGlassMenuItem),
        ),
      );
      final listening = option('在听');
      final charity = option('做公益');
      final left = option('找人一起听');
      final right = option('加油');
      expect(listening.width, closeTo(left.width + right.width, 1));
      expect(charity.width, listening.width);
      expect(listening.bottom, lessThanOrEqualTo(charity.top));
      expect(charity.bottom, lessThanOrEqualTo(left.top));
      expect(left.top, right.top);
      expect(left.left, lessThan(right.left));
      expect(find.text('加油').hitTestable(), findsOneWidget);
      expect(option('等春天').width, left.width);
      expect(supportReads, 1);
      final stateList = find.descendant(
        of: find.byKey(menu),
        matching: find.byType(Scrollable),
      );
      // A long catalog opens with its visible rows. Both ends remain
      // reachable with the original grid and click targets.
      expect(find.text('测试状态 30'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('测试状态 30'),
        300,
        scrollable: stateList,
      );
      expect(find.text('测试状态 30').hitTestable(), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('在听'),
        -300,
        scrollable: stateList,
      );
      await tester.pumpAndSettle();
      await shot151(tester, 'netease-status-grid');
      expect(
        find.byWidgetPredicate((widget) {
          if (widget is! Image) return false;
          final image = widget.image;
          final provider = image is ResizeImage ? image.imageProvider : image;
          return provider is NetworkImage && provider.url == first['iconUrl'];
        }),
        findsOneWidget,
      );
      // A render callback cannot retain a modal route after cancel or back.
      await tester.tapAt(const Offset(12, 720));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final returningShadow = find.byKey(
        const ValueKey('liquid-glass-morph-handoff-shadow'),
      );
      expect(tester.widget<easy.LiquidGlassShadow>(returningShadow).opacity, 0);
      expect(
        find.byKey(const ValueKey('beta-popover-reopen-anchor')),
        findsOneWidget,
      );
      await tester.tapAt(anchor.center);
      await tester.pumpAndSettle();
      expect(find.byKey(menu), findsOneWidget);
      expect(find.byType(BetaLiquidMenu), findsOneWidget);
      await tester.tapAt(const Offset(12, 720));
      var shadowBeforeHandoff = false;
      for (
        var frame = 0;
        frame < 48 && find.byType(BetaLiquidMenu).evaluate().isNotEmpty;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
        if (returningShadow.evaluate().isNotEmpty) {
          shadowBeforeHandoff |=
              tester.widget<easy.LiquidGlassShadow>(returningShadow).opacity >
              0;
        }
      }
      expect(shadowBeforeHandoff, isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(menu), findsNothing);
      expect(tester.getRect(find.byKey(trigger)), anchor);
      await tester.tap(find.byKey(trigger));
      await tester.pumpAndSettle();
      expect(find.byKey(menu), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(menu), findsNothing);
      expect(find.byType(BetaLiquidMenu), findsNothing);

      await tester.tap(find.byKey(trigger));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加油'));
      final syncing = find.text('状态同步中…');
      for (var frame = 0; frame < 70 && syncing.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byKey(menu), findsNothing);
      expect(writes, 1);
      expect(syncing, findsOneWidget);
      confirmation.complete(
        response({
          'code': 200,
          'data': {'type': 14, 'content': '加油'},
        }),
      );
      await tester.pumpAndSettle();
      expect(syncing, findsNothing);
      expect(find.text('加油'), findsOneWidget);
      expect(writes, 1);

      // Leaving the sliver releases its catalog request, while this account's
      // repository survives. A partial response and failed retry keep its rows.
      visibleStatus.value = false;
      await tester.pump();
      await tester.pump();
      visibleStatus.value = true;
      await tester.pumpAndSettle();
      expect(supportReads, 2);
      await tester.tap(find.byKey(trigger));
      await tester.pumpAndSettle();
      expect(find.text('网易云本次未返回其他可选状态'), findsOneWidget);
      expect(find.text('找人一起听').hitTestable(), findsOneWidget);
      final retry = find.text('重试读取状态');
      await tester.scrollUntilVisible(retry, 240, scrollable: stateList);
      await tester.tap(retry.hitTestable());
      await tester.pumpAndSettle();
      expect(supportReads, 3);
      expect(find.text('状态列表暂时无法加载'), findsOneWidget);
      expect(find.text('找人一起听').hitTestable(), findsOneWidget);
      expect(writes, 1);

      await tester.scrollUntilVisible(retry, 240, scrollable: stateList);
      await tester.tap(retry.hitTestable());
      await tester.pumpAndSettle();
      expect(supportReads, 4);
      expect(find.text('加油').hitTestable(), findsWidgets);
      expect(find.text('找人一起听'), findsNothing);
      final field = tester.widget<Positioned>(
        find.byKey(const ValueKey('beta-menu-morph-field')),
      );
      final menuSize = tester.getSize(find.byKey(menu));
      expect(field.height, closeTo(menuSize.height, 1));
      expect(field.height, lessThan(180));
    },
  );

  test(
    'public profile keeps platform location but hides locked favorites',
    () async {
      final users = NeteaseUserRepository(
        repository(
          MockClient((request) async {
            if (request.url.path.contains('/user/detail')) {
              return response({
                'code': 200,
                'level': 7,
                'ipLocation': {'location': '海南'},
                'profile': {
                  'userId': 77,
                  'nickname': '公开昵称',
                  'backgroundUrl': 'https://p1.music.126.net/example.jpg',
                },
              });
            }
            return response({
              'code': 200,
              'playlist': [
                {
                  'id': 8,
                  'name': '公开歌单',
                  'privacy': 0,
                  'trackCount': 5,
                  'creator': {'userId': 77},
                },
                {
                  'id': 9,
                  'name': '用户设置的私密标题',
                  'privacy': 10,
                  'specialType': 5,
                  'trackCount': 14,
                  'creator': {'userId': 77},
                },
              ],
            });
          }),
        ),
      );
      final profile = await users.profile('77');
      expect(profile.ipLocation, '海南');
      expect(profile.background, endsWith('/example.jpg'));
      final page = await users.playlists('77', 0);
      expect(page.items.first.visible, isTrue);
      expect(page.items.last.visible, isFalse);
      expect(page.items.last.name, '喜欢的音乐');
      expect(page.items.last.trackCount, 0);
    },
  );
  test(
    'saved MVs with vid/title/coverUrl retain their navigation and real cover',
    () {
      final item = NeteaseFeaturesRepository.parse({
        'vid': 10910895,
        'title': '陪你去流浪',
        'coverImgUrl': '',
        'coverUrl': 'http://p1.music.126.net/fixture.jpg',
        'creator': [
          {'userName': '薛之谦'},
        ],
      }, NeteaseEntity.mv);
      expect(item.id, '10910895');
      expect(item.name, '陪你去流浪');
      expect(item.cover, 'https://p1.music.126.net/fixture.jpg');
      expect(item.subtitle, '薛之谦');
    },
  );
  test('empty cover fields do not mask later valid playlist image fields', () {
    expect(
      firstArtworkUri(['', null, 'http://p1.music.126.net/cover.jpg']),
      'https://p1.music.126.net/cover.jpg',
    );
    expect(firstArtworkUri(['', null]), '');
  });
  test(
    'account switch cancels the old quality operation without leaving the new account busy',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audio = _PendingQualityAudio();
      addTearDown(audio.debugDispose);
      final c = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          platformAccountProvider.overrideWith(TestAccount.new),
          currentTrackProvider.overrideWithValue(recording()),
          audioHandlerProvider.overrideWithValue(audio),
        ],
      );
      addTearDown(c.dispose);
      await c.read(platformAccountProvider.future);
      final pending = c
          .read(platformQualityProvider.notifier)
          .select(PlatformAudioQuality.jyMaster);
      expect(c.read(platformQualityProvider).switching, true);
      (c.read(platformAccountProvider.notifier) as TestAccount).replace('8');
      expect(c.read(platformQualityProvider).switching, false);
      audio.pending.complete(false);
      expect(await pending, false);
      expect(c.read(platformQualityProvider).switching, false);
      expect(
        prefs.getString('${PlatformQualityController.preferenceKey}_netease'),
        isNull,
      );
    },
  );
  const levels = [
    'standard',
    'higher',
    'exhigh',
    'lossless',
    'hires',
    'jyeffect',
    'sky',
    'jymaster',
    'dolby',
    'vivid',
  ];
  for (final level in levels) {
    test(
      'official $level retains its actual tier, including spatial encodings',
      () async {
        final music = repository(
          MockClient((request) async {
            final wire = eapiBody(request);
            expect(wire['level'], level);
            final advanced = {'jymaster', 'sky', 'vivid'}.contains(level);
            expect(wire['encodeType'], advanced ? 'aac' : 'flac');
            if (advanced) {
              expect(wire['trialMode'], 1);
              expect(wire['faql'], 0);
              expect(wire['header']['os'], 'android');
              expect(wire['header']['appver'], '9.6.15');
              expect(wire['header']['versioncode'], '9006015');
            } else {
              expect(wire, isNot(contains('trialMode')));
            }
            if (level == 'sky') {
              expect(wire['immerseType'], 'c51');
              expect(wire['degradeImmerseType'], 'ste');
            }
            return response({
              'code': 200,
              'data': [
                {
                  'url': 'https://audio.example/song',
                  'level': level,
                  'br': 256000,
                  'time': 274000,
                },
              ],
            });
          }),
        );
        final quality = PlatformAudioQuality.fromNeteaseLevel(level)!;
        final track = await music.resolve(
          recording(),
          quality,
          requireQuality: true,
        );
        expect(track.playbackQuality, quality.code);
        expect(track.isPreview, false);
      },
    );
  }

  test('advanced resource flags belong to the requested recording', () async {
    final song = recording();
    final id = int.parse(NeteaseMusicRepository.songId(song.id));
    final music = repository(
      MockClient(
        (_) async => response({
          'code': 200,
          'songs': [
            {'id': id},
          ],
          'privileges': [
            {'id': id + 1, 'flag': 0x200000},
            {'id': id, 'flag': 0x10000 | 0x40000},
          ],
        }),
      ),
    );
    expect(await music.qualities(song.id), {
      PlatformAudioQuality.jyMaster,
      PlatformAudioQuality.sky,
    });
  });

  for (final tier in [MembershipBadgeTier.vip, MembershipBadgeTier.svip]) {
    test(
      'sparse catalogue probes only verified ${tier.name} upgrades',
      () async {
        final requested = <String>[];
        final music = repository(
          MockClient((request) async {
            if (request.url.path == '/weapi/v3/song/detail') {
              return response({
                'code': 200,
                'songs': [
                  {'id': 7},
                ],
              });
            }
            expect(request.url.path, '/eapi/song/enhance/player/url/v1');
            final level = eapiBody(request)['level'] as String;
            requested.add(level);
            return response({
              'code': 200,
              'data': [
                {
                  'id': 7,
                  'url': 'https://audio.example/$level',
                  'level': level == 'vivid' ? 'lossless' : level,
                },
              ],
            });
          }),
        );
        final container = ProviderContainer(
          overrides: [
            platformAccountProvider.overrideWith(TestAccount.new),
            neteaseMusicRepositoryProvider.overrideWithValue(music),
            neteaseOfficialMembershipProvider.overrideWith(
              (_) => NeteaseMembershipInfo(tier: tier),
            ),
          ],
        );
        addTearDown(container.dispose);
        await container.read(platformAccountProvider.future);
        await container.read(neteaseOfficialMembershipProvider.future);
        final provider = platformPlaybackQualitiesProvider(recording());
        final subscription = container.listen(provider, (_, _) {});
        addTearDown(subscription.close);
        final catalogue = await container.read(provider.future);
        if (tier == MembershipBadgeTier.svip) {
          expect(requested.toSet(), {'jymaster', 'sky', 'vivid'});
          expect(
            catalogue.values.keys,
            unorderedEquals([
              PlatformAudioQuality.jyMaster,
              PlatformAudioQuality.sky,
            ]),
          );
        } else {
          expect(requested, isEmpty);
          expect(catalogue.values, isEmpty);
        }
      },
    );
  }

  test('unsupported AV3A stays unavailable on manual selection', () async {
    final requested = <String>[];
    final song = recording();
    final music = repository(
      MockClient((request) async {
        final level = eapiBody(request)['level'] as String;
        requested.add(level);
        final vivid = level == 'vivid';
        return response({
          'code': 200,
          'data': [
            {
              'id': NeteaseMusicRepository.songId(song.id),
              'url': 'https://audio.example/song.${vivid ? 'av3a' : 'flac'}',
              'level': level,
              'type': vivid ? 'av3a' : 'flac',
            },
          ],
        });
      }),
    );
    await expectLater(
      music.resolve(song, PlatformAudioQuality.vivid, requireQuality: true),
      throwsA(isA<MusicPlatformException>()),
    );
    final automatic = await music.resolve(song, PlatformAudioQuality.vivid);
    expect(requested, ['vivid', 'vivid', 'dolby']);
    expect(automatic.audioOrigin?.isNetease, isTrue);
    expect(automatic.playbackQuality, PlatformAudioQuality.dolby.code);
  });

  test(
    'authenticated full AV3A keeps its signed CDN path over HTTPS',
    () async {
      final song = recording();
      final music = repository(
        MockClient((request) async {
          expect(eapiBody(request)['level'], 'vivid');
          return response({
            'code': 200,
            'data': [
              {
                'id': NeteaseMusicRepository.songId(song.id),
                'url': 'http://m801.music.126.net/full.mp4?auth=a%2Fb%2Bc',
                'level': 'vivid',
                'type': 'audio/av3a',
              },
            ],
          });
        }),
        supportsVivid: () async => true,
      );
      final stream = await music.resolve(
        song,
        PlatformAudioQuality.vivid,
        requireQuality: true,
      );
      expect(stream.playbackQuality, PlatformAudioQuality.vivid.code);
      expect(stream.audioOrigin?.encoding, AudioOrigin.av3a);
      expect(
        stream.audioAsset,
        'https://m801.music.126.net/full.mp4?auth=a%2Fb%2Bc',
      );
      expect(stream.isPreview, isFalse);
    },
  );

  test('AV3A needs a supported discrete layout and cannot upmix stereo', () {
    expect(AndroidVividPlayback.outputChannels(12, {6, 8}), 8);
    expect(AndroidVividPlayback.outputChannels(6, {6, 8}), 6);
    expect(AndroidVividPlayback.outputChannels(6, {8}), isNull);
    expect(AndroidVividPlayback.outputChannels(2, {4, 6, 8}), isNull);
  });

  test('advanced selection requires a matching full stream', () async {
    final song = recording();
    final id = int.parse(NeteaseMusicRepository.songId(song.id));
    for (final extra in [
      {'id': id + 1},
      {'code': 404},
      {
        'freeTrialInfo': {'start': 0, 'end': 30},
      },
    ]) {
      final music = repository(
        MockClient(
          (_) async => response({
            'code': 200,
            'data': [
              {
                'id': id,
                'url': 'https://audio.example/song.flac',
                'level': 'jymaster',
                ...extra,
              },
            ],
          }),
        ),
      );
      await expectLater(
        music.resolve(
          song,
          PlatformAudioQuality.jyMaster,
          requireQuality: true,
        ),
        throwsA(isA<MusicPlatformException>()),
      );
    }
  });

  test(
    'enhanced request cannot turn a downgraded FLAC into a selected master',
    () async {
      final music = repository(
        MockClient(
          (_) async => response({
            'code': 200,
            'data': [
              {
                'url': 'https://audio.example/song',
                'level': 'lossless',
                'br': 900000,
              },
            ],
          }),
        ),
      );
      final source = SourceFixture('anonymous');
      final fallback = NeteaseFallbackResolver([
        source,
      ], MockClient((_) async => response({})));
      await expectLater(
        resolveNeteaseTrack(
          music: music,
          fallback: fallback,
          allowFallback: true,
          current: () => true,
          track: recording(),
          quality: PlatformAudioQuality.jyMaster,
          requireQuality: true,
        ),
        throwsA(isA<MusicPlatformException>()),
      );
      expect(source.searches, 0);
    },
  );
  test('existing Kugou persistence codes and fallback order are unchanged', () {
    expect(PlatformAudioQuality.values.take(4).map((v) => v.code), [
      '128',
      '320',
      'flac',
      'high',
    ]);
    expect(PlatformAudioQuality.hiRes.fallbackChain.map((v) => v.code), [
      'high',
      'flac',
      '320',
      '128',
    ]);
    expect(
      PlatformAudioQuality.fromNeteaseLevel('higher'),
      isNot(PlatformAudioQuality.high),
    );
  });
  test(
    'account level survives independent profile failure without a batch request',
    () async {
      final paths = <String>[];
      final music = repository(
        MockClient((req) async {
          paths.add(req.url.path);
          if (req.url.path.endsWith('/nuser/account/get')) {
            throw const SocketException('fixture reset');
          }
          if (req.url.path.endsWith('/user/level')) {
            return response({
              'code': 200,
              'data': {
                'level': 9,
                'nextPlayCount': 20000,
                'nowPlayCount': 17874,
                'nextLoginCount': 365,
                'nowLoginCount': 400,
                'info': '<b>60G</b>音乐云盘',
              },
            });
          }
          return response({'code': 200, 'mvCount': 0, 'artistCount': 8});
        }),
      );
      final overview = await loadNeteaseAccountOverview(music);
      expect(overview.level!.level, 9);
      expect(overview.level!.songsRemaining, 2126);
      expect(overview.level!.daysRemaining, 0);
      expect(overview.level!.benefits, '60G音乐云盘');
      expect(overview.failed, ['账号资料']);
      expect(overview.counts['artistCount'], 8);
      expect(paths, hasLength(3));
      expect(paths.any((p) => p.contains('/batch')), false);
    },
  );
  test('missing official level is unknown, while valid zero is retained', () {
    expect(
      NeteaseAccountLevel.parse({
        'data': {'level': 0},
      })!.level,
      0,
    );
    for (final value in [null, -1, 11, 'not-level']) {
      expect(
        NeteaseAccountLevel.parse({
          'data': {'level': value},
        }),
        isNull,
      );
    }
  });
  test(
    'level failure preserves real profile/counts and does not invent Lv.0',
    () async {
      final music = repository(
        MockClient((r) async {
          if (r.url.path.endsWith('/user/level')) {
            throw const SocketException('fixture');
          }
          if (r.url.path.endsWith('/nuser/account/get')) {
            return response({
              'code': 200,
              'profile': {'nickname': '测试用户'},
            });
          }
          return response({'code': 200, 'mvCount': 3});
        }),
      );
      final value = await loadNeteaseAccountOverview(music);
      expect(value.level, isNull);
      expect(value.profile['nickname'], '测试用户');
      expect(value.counts['mvCount'], 3);
      expect(value.failed, ['账号等级']);
    },
  );
  test(
    'purchased song IDs hydrate into playable rows instead of a count fact',
    () async {
      final music = repository(
        MockClient(
          (r) async => r.url.path.contains('mybought')
              ? response({
                  'code': 200,
                  'count': 1,
                  'data': [
                    {'songId': 7, 'price': 2},
                  ],
                })
              : response({
                  'code': 200,
                  'songs': [
                    {
                      'id': 7,
                      'name': '已购歌曲',
                      'ar': [
                        {'name': '歌手'},
                      ],
                      'al': {'name': '专辑'},
                      'dt': 274000,
                    },
                  ],
                }),
        ),
      );
      final payload = await NeteaseFullRepository(
        music,
      ).run(endpoint('/song/purchased'), {});
      final content = NeteaseContent.parse(payload, '/song/purchased');
      expect(content.rows.single.track!.id, 'netease_7');
      expect(content.rows.single.track!.title, '已购歌曲');
    },
  );
  test(
    'successful zero-count collection stays empty; account facts are not collections',
    () {
      expect(neteaseIsCollection('/song/purchased'), true);
      expect(neteaseIsCollection('/mv/sublist'), true);
      expect(neteaseIsCollection('/user/level'), false);
      expect(
        NeteaseContent.parse({
          'code': 200,
          'count': 0,
          'data': [],
        }, '/song/purchased').rows,
        isEmpty,
      );
    },
  );
  test('known MV CDN upgrades to TLS without changing signed query or path', () {
    const original =
        'http://vodkgeyttp8.vod.126.net/cloudmusic/fixture.mp4?wsSecret=fixture%2Fvalue&wsTime=1';
    final target = neteaseMediaUri(original)!;
    expect(target.scheme, 'https');
    expect(target.path, Uri.parse(original).path);
    expect(target.query, Uri.parse(original).query);
    expect(neteaseMediaUri('http://private.example/a')!.scheme, 'http');
    expect(neteaseMediaUri('https://user:password@vod.test/a'), isNull);
    expect(neteaseMediaUri('file:///tmp/video'), isNull);
  });
  test(
    'native local directory failure keeps the local error and never becomes a network error',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            AudioDownloadStorage.channel,
            (call) async => throw PlatformException(
              code: 'permission',
              message: '保存目录授权已失效',
            ),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(AudioDownloadStorage.channel, null),
      );
      await expectLater(
        const AudioDownloadStorage().openDirectory(
          uri: 'content://fixture/tree/a',
        ),
        throwsA(
          isA<DownloadStorageException>().having(
            (e) => e.message,
            'message',
            '保存目录授权已失效',
          ),
        ),
      );
    },
  );
}
