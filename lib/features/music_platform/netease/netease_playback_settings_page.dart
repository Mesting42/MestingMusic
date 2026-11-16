import '../../../shared/widgets/beta_selection_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/route_settled_content.dart';
import '../../../shared/widgets/music_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../platform_backend_providers.dart';
import '../presentation/platform_design.dart';
import '../presentation/platform_feedback.dart';
import 'netease_features_page.dart';
import 'netease_features_repository.dart';
import 'netease_fallback.dart';
import 'netease_listening_reporter.dart';
import 'netease_source_settings_panel.dart';
import 'netease_account_source_info.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import 'footprint/official_footprint_page.dart';
import 'diagnostics/netease_listening_audit_page.dart';

class NeteasePlaybackSettingsPage extends ConsumerStatefulWidget {
  const NeteasePlaybackSettingsPage({super.key});
  @override
  ConsumerState<NeteasePlaybackSettingsPage> createState() =>
      _PlaybackSettingsState();
}

class _PlaybackSettingsState
    extends ConsumerState<NeteasePlaybackSettingsPage> {
  @override
  Widget build(BuildContext context) {
    if (!ref.watch(usesNeteaseProvider)) {
      return const PlatformPageFrame(
        settingsPage: true,
        title: '网易云播放设置',
        child: Center(child: Text('请返回并切换到网易云账号')),
      );
    }
    return PlatformPageFrame(
      settingsPage: true,
      title: '网易云播放与同步',
      child: BetaGlassScrollBody.slivers(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 190),
        slivers: [
          SliverList.list(
            children: [
              BetaSwitchTile(
                title: const Text('备用音源'),
                subtitle: const Text('原曲不可播放或仅可试听时尝试补源，严格匹配同一录音版本'),
                value: ref.watch(neteaseFallbackEnabledProvider),
                onChanged: (value) async {
                  try {
                    await ref
                        .read(neteaseFallbackEnabledProvider.notifier)
                        .setEnabled(value);
                  } catch (e) {
                    if (context.mounted) showPlatformFailure(context, e);
                  }
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '$neteaseAutomaticSourceOrder。酷狗账号补源使用独立保存的酷狗登录，公开备用音源只接收歌曲信息。实际音质以返回文件为准。',
                ),
              ),
            ],
          ),
          const NeteaseSourceSettingsPanel(sliver: true),
          SliverList.list(
            children: [
              BetaSwitchTile(
                title: const Text('网易云播放记录上报'),
                subtitle: const Text(
                  '网易云官方音源同步最近播放和真实收听时长。第三方音源只保存在本机。暂停、缓冲和拖动不计时。',
                ),
                value: ref.watch(neteaseListeningEnabledProvider),
                onChanged: (value) async {
                  try {
                    await ref
                        .read(neteaseListeningEnabledProvider.notifier)
                        .setEnabled(value);
                  } catch (e) {
                    if (context.mounted) showPlatformFailure(context, e);
                  }
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: RouteSettledContent(
                  builder: _receiptSummary,
                  placeholder: _listenPlaceholder,
                ),
              ),
              ListTile(
                key: const ValueKey('netease-official-footprint'),
                title: const Text('云村听歌足迹'),
                subtitle: const Text('官方今日、当前月及历史总时长 · 历史月报核对'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MestingPageRoute<void>(
                    builder: (_) => const OfficialFootprintPage(),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: RouteSettledContent(
                  builder: _pendingSummary,
                  placeholder: _listenPlaceholder,
                ),
              ),
              BetaGlassButton(
                onPressed: !ref.watch(neteaseListeningEnabledProvider)
                    ? null
                    : () async {
                        await ref
                            .read(neteaseListeningReporterProvider)
                            ?.recoverPending();
                      },
                child: const Text('同步确定未发送的记录'),
              ),
              const SizedBox(height: 16),
              BetaGlassButton(
                key: const ValueKey('netease-monthly-audit'),
                onPressed: () => Navigator.of(context).push(
                  MestingPageRoute<void>(
                    builder: (_) => const NeteaseListeningAuditPage(),
                  ),
                ),
                child: const Text('按月听歌上报诊断'),
              ),
              for (final feed in [
                NeteaseFeed.recentSongs,
                NeteaseFeed.recentPlaylists,
                NeteaseFeed.recentAlbums,
                NeteaseFeed.week,
                NeteaseFeed.allTime,
              ])
                ListTile(
                  title: Text(NeteaseFeaturesRepository.titles[feed]!),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openNeteaseFeed(context, feed),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Widget _receiptSummary(BuildContext context) => const _ListeningSummaryText();
Widget _pendingSummary(BuildContext context) =>
    const _ListeningSummaryText(pending: true);

const _listenPlaceholder = MusicSkeletonRows(
  count: 1,
  rowHeight: 42,
  artwork: false,
  animated: false,
);

class _ListeningSummaryText extends ConsumerWidget {
  const _ListeningSummaryText({this.pending = false});

  final bool pending;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(neteaseListeningSummaryProvider);
    final value = summary.value;
    if (value == null) {
      void retry() => ref.invalidate(neteaseListeningSummaryProvider);
      return summary.hasError
          ? TextButton(onPressed: retry, child: const Text('读取未完成，点击重试'))
          : MusicSkeletonLoading(
              label: '网易云上报记录',
              onRetry: retry,
              child: _listenPlaceholder,
            );
    }
    if (pending) {
      final held = value.held == 0 ? '' : '\n本机保留 ${value.held} 条待核对记录，补发时跳过。';
      return Text(
        '官方音源待结束或待发送的真实收听约 ${value.pendingSeconds ~/ 60} 分钟。仅补发确定未发送的记录。$held',
      );
    }
    return Text(
      '接口已接收 ${value.accepted} 条 · 云端最近播放已确认 ${value.confirmed} 条 · 请求结果未确认 ${value.uncertain} 条\n云端记录可能延迟，累计听歌时长以网易云处理为准。',
    );
  }
}
