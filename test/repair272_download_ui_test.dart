import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/downloads/audio_download_quality.dart';
import 'package:mesting_music/features/downloads/member_download_quality_sheet.dart';
import 'package:mesting_music/features/downloads/netease_download_options.dart';
import 'package:mesting_music/features/music_platform/domain/membership_badge.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'support/release_144_qa.dart';
import 'repair272_download_test.dart' show recording272;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize144QA);
  for (final compact in [false, true]) {
    for (final dark in [false, true]) {
      for (final member in [false, true]) {
        testWidgets(
          'member download default and override member=$member dark=$dark compact=$compact',
          (tester) async {
            tester.view.physicalSize = Size(compact ? 320 : 390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            SharedPreferences.setMockInitialValues({
              'netease_local_svip': true,
            });
            final prefs = await SharedPreferences.getInstance();
            final container = ProviderContainer(
              overrides: [
                sharedPreferencesProvider.overrideWithValue(prefs),
                neteaseOfficialMembershipProvider.overrideWith(
                  (_) async => NeteaseMembershipInfo(
                    tier: member ? MembershipBadgeTier.vip : null,
                  ),
                ),
                memberDownloadQualitiesProvider.overrideWith(
                  (_, _) async => {
                    if (compact) ...PlatformAudioQuality.values,
                    PlatformAudioQuality.jyMaster,
                    PlatformAudioQuality.jyEffect,
                    PlatformAudioQuality.hiRes,
                  },
                ),
                downloadSongQualitiesProvider.overrideWith(
                  (_, _) async => {
                    PlatformAudioQuality.standard,
                    PlatformAudioQuality.high,
                  },
                ),
              ],
            );
            AudioDownloadSelection? selection;
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: container,
                child: MaterialApp(
                  theme: theme144(dark),
                  builder: (context, child) => RepaintBoundary(
                    key: const ValueKey('download272-capture'),
                    child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(compact ? 1.3 : 1),
                      ),
                      child: child!,
                    ),
                  ),
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => TextButton(
                        onPressed: () async =>
                            selection = await chooseAudioDownloadSelection(
                              context,
                              [recording272],
                            ),
                        child: const Text('打开下载'),
                      ),
                    ),
                  ),
                ),
              ),
            );
            addTearDown(() async {
              await tester.pumpWidget(const SizedBox());
              container.dispose();
            });
            Future<void> settle() async {
              for (var i = 0; i < 8; i++) {
                await tester.pump(const Duration(milliseconds: 100));
              }
              expect(tester.takeException(), isNull);
            }

            Future<void> tapVisible(Finder finder) async {
              await tester.ensureVisible(finder);
              await tester.pump();
              await tester.tap(finder);
              await settle();
            }

            await tester.tap(find.text('打开下载'));
            await settle();
            if (!member) {
              expect(find.byType(MemberDownloadQualitySheet), findsNothing);
              expect(find.text('标准'), findsOneWidget);
              expect(find.text('超清母带'), findsNothing);
              await tester.tap(
                find.byKey(const ValueKey('download-quality-320')),
              );
              await settle();
              expect(selection?.quality, PlatformAudioQuality.high);
              expect(selection?.source, isNull);
              return;
            }
            expect(find.text('下载 · 超清母带').hitTestable(), findsOneWidget);
            expect(find.text('最高可下载'), findsOneWidget);
            if (const bool.fromEnvironment('CAPTURE_144')) {
              await tester.runAsync(() async {
                final boundary = tester.renderObject<RenderRepaintBoundary>(
                  find.byKey(const ValueKey('download272-capture')),
                );
                final image = await boundary.toImage();
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final path = File(
                  'D:/AnLi/.codex-artifacts/2026-11-16-repair272/ui/member-download-$dark-$compact.png',
                );
                await path.parent.create(recursive: true);
                await path.writeAsBytes(bytes!.buffer.asUint8List());
                image.dispose();
              });
            }
            await tapVisible(
              find.byKey(const ValueKey('member-download-confirm')),
            );
            expect(selection?.quality, PlatformAudioQuality.jyMaster);
            expect(selection?.source, NeteaseTrackSource.official);

            await tester.tap(find.text('打开下载'));
            await settle();
            await tapVisible(
              find.byKey(const ValueKey('member-download-quality-high')),
            );
            await tapVisible(
              find.byKey(const ValueKey('member-download-confirm')),
            );
            expect(selection?.quality, PlatformAudioQuality.hiRes);

            await tester.tap(find.text('打开下载'));
            await settle();
            await tapVisible(
              find.byKey(const ValueKey('member-download-source')),
            );
            await tapVisible(
              find.byKey(const ValueKey('member-download-source-kuwo')),
            );
            expect(find.text('超清母带'), findsNothing);
            await tapVisible(
              find.byKey(const ValueKey('member-download-quality-flac')),
            );
            await tapVisible(
              find.byKey(const ValueKey('member-download-confirm')),
            );
            expect(selection?.quality, PlatformAudioQuality.lossless);
            expect(selection?.source, NeteaseTrackSource.kuwo);
          },
        );
      }
    }
  }
}
