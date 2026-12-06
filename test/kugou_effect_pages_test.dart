import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/data/platform_effects_repository.dart'
    as data;
import 'package:mesting_music/features/music_platform/platform_effects_providers.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_effect_catalog_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_effect_catalog.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/kugou_official_pcm_providers.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_effect_ambient_page.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_effect_info_page.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_effect_search_page.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_official_effect_catalog_page.dart';
import 'package:mesting_music/features/music_platform/presentation/music_effects_page.dart';

import 'support/release_143_qa.dart' show initialize143QA, theme143, capture143;
import 'support/pump_artwork_ready.dart';
import 'support/deterministic_audio_player.dart';

const _captureKey = ValueKey('effects143-render');
const _output = String.fromEnvironment('QUEUE143_UI_OUTPUT');

class _Guest extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => null;
}

class _KugouOwner extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: 'effect-fixture', token: 'local-fixture');
}

class _NeteaseOwner extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    platform: MusicPlatform.netease,
    userId: 'effect-fixture',
    token: 'local-fixture',
  );
}

const _effect = KugouEffectCatalogItem(
  id: 'A17',
  name: 'Livehouse',
  icon: 'assets/images/kugou_effects/A17.png',
  description: '官方现场音效目录',
  kind: KugouEffectCatalogKind.official,
  type: 1,
);

class _Catalog extends KugouEffectCatalogRepository {
  _Catalog()
    : super(
        KugouEffectApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected HTTP request'),
            ),
            currentIdentity: () => null,
            device: () async => {},
          ),
        ),
      );
  final searches = <String, Completer<KugouEffectSearchPage>>{};
  final requestedCategories = <int>[];
  @override
  Future<KugouEffectIndex> index({PlatformSession? owner}) async =>
      const KugouEffectIndex(
        selected: [_effect],
        vip: [_effect],
        official: [_effect],
        dts: [],
        cards: [],
      );
  @override
  Future<List<KugouEffectCard>> cards(
    Iterable<int> ids, {
    KugouEffectIndex? index,
  }) async => [];
  @override
  Future<List<KugouEffectCatalogItem>> dtsList() async => [];
  @override
  Future<List<String>> hotwords() async => ['Livehouse'];
  @override
  Future<KugouEffectSearchPage> search(String keyword, {int page = 1}) =>
      (searches[keyword] ??= Completer<KugouEffectSearchPage>()).future;
  @override
  Future<List<KugouEffectAmbientCategory>> ambientCategories() async => const [
    KugouEffectAmbientCategory(1, '自然', ''),
    KugouEffectAmbientCategory(2, '城市', ''),
  ];
  @override
  Future<KugouEffectAmbientPage> ambientSounds(
    int classifyId, {
    int page = 1,
  }) async {
    requestedCategories.add(classifyId);
    return KugouEffectAmbientPage([
      KugouEffectAmbientSound(
        id: classifyId,
        name: classifyId == 1 ? '雨声' : '街角',
        description: '合成目录资料',
        icon: '',
        classifyId: classifyId,
        classifyName: '',
        author: '合成作者',
      ),
    ], false);
  }
}

class _LocalEffects extends data.PlatformEffectsRepository {
  _LocalEffects(super.api);

  @override
  Future<data.MusicEffectsPage> list(
    data.MusicEffectsCatalog catalog, {
    int page = 1,
    String? brandId,
    bool newest = false,
  }) async => data.MusicEffectsPage([
    data.MusicSoundEffect(
      id: catalog.name,
      name: '${catalog.name} 音效',
      preset: '人声',
    ),
  ], false);
}

class _OfflineMusicServer implements MusicServer {
  @override
  Future<Uri> start() async =>
      throw StateError('UI fixture cannot start a real server');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize143QA);
  Future<void> mount(
    WidgetTester tester,
    Widget page,
    _Catalog catalog,
    bool dark, {
    KugouOfficialPcmController? pcm,
    bool netease = false,
  }) async {
    final (preferences, handler) = (await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      return (
        await SharedPreferences.getInstance(),
        MestingAudioHandler(tracks: [], player: DeterministicAudioPlayer()),
      );
    }))!;
    final client = MockClient(
      (_) async => throw StateError('Unexpected HTTP request'),
    );
    final api = MusicPlatformApi(server: _OfflineMusicServer(), client: client);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        audioHandlerProvider.overrideWithValue(handler),
        musicPlatformApiProvider.overrideWithValue(api),
        platformEffectsRepositoryProvider.overrideWithValue(_LocalEffects(api)),
        platformAccountProvider.overrideWith(
          netease
              ? _NeteaseOwner.new
              : pcm == null
              ? _Guest.new
              : _KugouOwner.new,
        ),
        if (pcm != null) kugouOfficialPcmProvider.overrideWithValue(pcm),
        kugouEffectCatalogRepositoryProvider.overrideWithValue(catalog),
      ],
    );
    await container.read(platformAccountProvider.future);
    await tester.runAsync(
      () => container.read(kugouOfficialEffectCatalogProvider.future),
    );
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme143(dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: RepaintBoundary(key: _captureKey, child: child!),
          ),
          home: Scaffold(body: SafeArea(child: page)),
        ),
      ),
    );
    await tester.pump();
    await pumpArtworkReady(tester);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        container.dispose();
        client.close();
        await handler.debugDispose();
      });
    });
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!capture143 || _output.isEmpty) return;
    final render = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final imageFuture = render.toImage();
    await tester.runAsync(() async {
      final image = await imageFuture;
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_output).create(recursive: true);
      await File(
        '$_output/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('NetEase has separate presets and community pages', (
    tester,
  ) async {
    final native = KugouOfficialPcmController(
      selectNative: (id) async => {
        'configured': id != null,
        'effectId': id ?? '',
        'failure': '',
      },
      readNative: () async => {'failure': ''},
      ownerCurrent: () => true,
    );
    addTearDown(native.dispose);
    await mount(
      tester,
      const MusicEffectsPage(),
      _Catalog(),
      false,
      pcm: native,
      netease: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('音效预设'), findsOneWidget);
    expect(find.text('社区与明星'), findsOneWidget);
    expect(find.text('3D丽音'), findsOneWidget);
    await tester.ensureVisible(find.text('3D丽音'));
    await tester.tap(find.text('3D丽音'));
    await tester.pumpAndSettle();
    expect(native.selectedId, 'A1');
    final presets = [
      '超重低音',
      '空间音效',
      '演唱会',
      '声乐古风',
      '纯净人声',
      '5.1全景',
      '3D旋转',
      '黑胶唱片',
    ];
    for (final preset in presets) {
      expect(find.text(preset), findsOneWidget);
    }

    await tester.tap(find.text('社区与明星'));
    await tester.pumpAndSettle();
    expect(find.text('社区'), findsOneWidget);
    expect(find.text('耳机'), findsOneWidget);
    expect(find.text('明星'), findsOneWidget);

    await tester.tap(find.text('音效预设'));
    await tester.pumpAndSettle();
    expect(native.selectedId, 'A1');
    expect(tester.takeException(), isNull);
    await native.select(null);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (id, name) in [
    ('A1', '3D丽音'),
    ('A2', '超重低音'),
    ('A3', '纯净人声'),
    ('A4', '3D旋转'),
    ('A6', '5.1全景'),
    ('A7', '黑胶唱片'),
    ('A9', '声乐古风'),
    ('A11', '演唱会'),
    ('A12', '空间音效'),
  ]) {
    testWidgets(
      '$id does not show account trial status for its free processor',
      (tester) async {
        await mount(
          tester,
          KugouEffectInfoPage(
            KugouOfficialEffectInfo(
              id: id,
              name: name,
              description: '',
              icon: '',
              trialType: 1,
            ),
          ),
          _Catalog(),
          true,
        );
        expect(find.text('登录酷狗后可使用这款音效。'), findsOneWidget);
        expect(find.textContaining('试听'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final dark in [false, true]) {
    testWidgets(
      'normal effect entry opens official home in narrow large text dark=$dark',
      (tester) async {
        await mount(tester, const MusicEffectsPage(), _Catalog(), dark);
        expect(find.text('酷狗音效'), findsOneWidget);
        expect(find.text('官方音效'), findsOneWidget);
        expect(find.text('社区与明星音效'), findsOneWidget);
        expect(find.text('共 9 款'), findsOneWidget);
        expect(find.text('Livehouse'), findsNothing);
        expect(find.byTooltip('搜索音效'), findsOneWidget);
        expect(find.text('多音轨'), findsNothing);
        expect(find.text('环境'), findsNothing);
        expect(find.text('会员专区'), findsNothing);
        await capture(tester, 'official-home-${dark ? 'dark' : 'light'}');
        await tester.tap(find.text('社区与明星音效'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(find.text('社区'), findsOneWidget);
        expect(find.text('明星'), findsOneWidget);
        expect(find.text('耳机'), findsNothing);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('community 音效'), findsOneWidget);
        await tester.tap(find.text('明星'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('artist 音效'), findsOneWidget);
        expect(find.text('community 音效'), findsNothing);
        expect(tester.takeException(), isNull);
        await capture(tester, 'community-home-${dark ? 'dark' : 'light'}');
      },
    );
    testWidgets(
      'official more changes to the verified newest order dark=$dark',
      (tester) async {
        await mount(
          tester,
          const KugouOfficialEffectCatalogPage(),
          _Catalog(),
          dark,
        );
        final before = tester.widgetList<ListTile>(find.byType(ListTile)).first;
        expect(before.key, const ValueKey('official-effect-A1'));
        final glyph = tester.widget<Image>(
          find
              .descendant(
                of: find.byKey(before.key!),
                matching: find.byType(Image),
              )
              .first,
        );
        expect(glyph.colorBlendMode, BlendMode.srcIn);
        expect(glyph.color, isNot(const Color(0xffffcc92)));
        await tester.tap(find.text('最新'));
        await tester.pump(const Duration(milliseconds: 300));
        final after = tester.widgetList<ListTile>(find.byType(ListTile)).first;
        expect(after.key, const ValueKey('official-effect-A12'));
        expect(tester.takeException(), isNull);
        await capture(tester, 'official-newest-${dark ? 'dark' : 'light'}');
      },
    );
  }

  testWidgets(
    'official row toggles playback and its arrow only opens details',
    (tester) async {
      final selections = <String?>[];
      final pcm = KugouOfficialPcmController(
        selectNative: (id) async {
          selections.add(id);
          return {'configured': id != null, 'effectId': id, 'failure': ''};
        },
        readNative: () async => {'failure': ''},
        ownerCurrent: () => true,
      );
      addTearDown(pcm.dispose);
      await mount(
        tester,
        const KugouOfficialEffectCatalogPage(),
        _Catalog(),
        false,
        pcm: pcm,
      );
      await tester.tap(find.text('3D丽音'));
      await tester.pumpAndSettle();
      expect(selections, ['A1']);
      expect(find.byType(KugouEffectInfoPage), findsNothing);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('official-effect-A1')))
            .selected,
        isTrue,
      );
      await tester.tap(
        find.byKey(const ValueKey('official-effect-details-A1')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(KugouEffectInfoPage), findsOneWidget);
      expect(selections, ['A1']);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D丽音'));
      await tester.pumpAndSettle();
      expect(selections, ['A1', null]);
    },
  );

  testWidgets('a slower previous official search cannot replace a new result', (
    tester,
  ) async {
    final catalog = _Catalog();
    await mount(tester, const KugouOfficialEffectSearchPage(), catalog, false);
    await tester.enterText(find.byType(CupertinoSearchTextField), '先前');
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pump();
    await tester.enterText(find.byType(CupertinoSearchTextField), '现在');
    await tester.tap(find.widgetWithText(TextButton, '搜索'));
    await tester.pump();
    catalog.searches['现在']!.complete(
      const KugouEffectSearchPage(items: [_effect], hasMore: false),
    );
    await tester.pump();
    catalog.searches['先前']!.complete(
      const KugouEffectSearchPage(items: [], hasMore: false),
    );
    await tester.pump();
    expect(find.text('Livehouse'), findsOneWidget);
    expect(find.text('酷狗没有返回匹配的音效'), findsNothing);
    expect(tester.takeException(), isNull);
    await capture(tester, 'official-search');
  });

  testWidgets(
    'environment category changes clear the prior rows and fetch the chosen class',
    (tester) async {
      final catalog = _Catalog();
      await mount(tester, const KugouAmbientEffectsPage(), catalog, false);
      await tester.pump();
      await tester.pump();
      expect(find.text('雨声'), findsOneWidget);
      await tester.tap(find.text('城市'));
      await tester.pump();
      expect(find.text('雨声'), findsNothing);
      expect(find.text('街角'), findsOneWidget);
      expect(catalog.requestedCategories, [1, 2]);
      expect(tester.takeException(), isNull);
      await capture(tester, 'official-environment');
    },
  );
}
