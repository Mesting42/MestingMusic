import '../../shared/widgets/beta_selection_controls.dart';
import '../../shared/widgets/music_notice.dart';
import '../../shared/widgets/beta_content_insets.dart';
import '../../shared/widgets/music_skeleton.dart';
import '../../shared/widgets/route_settled_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import 'listening_sync/listening_sync_providers.dart';
import 'presentation/platform_design.dart';
import 'presentation/kugou_standard_authorization_page.dart';
import 'music_platform_providers.dart';
import 'domain/platform_session.dart';

/// Acknowledged transport and confirmed official entries remain visibly
/// different, especially after a timeout that must not be blindly repeated.
class ListeningSyncPage extends ConsumerWidget {
  const ListeningSyncPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(platformListeningSyncEnabledProvider);
    return PlatformPageFrame(
      settingsPage: true,
      title: '酷狗播放同步',
      child: ListView(
        padding: BetaContentInsets.musicPaddingOf(
          context,
          EdgeInsets.fromLTRB(24, 20, 24, 210),
        ),
        children: [
          BetaSwitchTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('同步播放历史与听歌时长'),
            subtitle: const Text('使用当前登录的酷狗账号'),
            value: enabled,
            onChanged: (value) async {
              try {
                await ref
                    .read(platformListeningSyncEnabledProvider.notifier)
                    .setEnabled(value);
              } on Object {
                if (context.mounted) {
                  showMusicNotice(
                    context,
                    icon: Icons.error_outline_rounded,
                    title: '设置暂未保存，请重试',
                    message: '',
                  );
                }
              }
            },
          ),
          const _OfficialStatisticsAuthorization(),
          const SizedBox(height: 24),
          const Text(
            '新播放记录在后台同步，暂停、缓冲和拖动进度不计入收听时长。本机听歌回顾、平台播放历史与官方听歌统计分别核对，本机回顾增加不代表官方日、周、月统计已入账。',
          ),
          const SizedBox(height: 24),
          const RouteSettledContent(
            builder: _summary,
            placeholder: _summaryPlaceholder,
          ),
          const SizedBox(height: 24),
          const Text(
            '请求已接收不代表官方时长已经入账。网络中断时保留结果待核对的记录，避免重复上报。明确拒绝的请求不重发，后续新播放独立处理；最终以酷狗实际记录为准。',
          ),
          const SizedBox(height: 24),
          BetaGlassButton(
            onPressed: () async {
              final container = ProviderScope.containerOf(
                context,
                listen: false,
              );
              await container
                  .read(platformListeningSyncProvider)
                  .verifyPending();
              if (context.mounted) {
                container.invalidate(platformListeningSyncSummaryProvider);
              }
            },
            child: const Text('刷新同步状态'),
          ),
        ],
      ),
    );
  }
}

class _OfficialStatisticsAuthorization extends ConsumerWidget {
  const _OfficialStatisticsAuthorization();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(
      platformAccountProvider.select(
        (value) => (
          value.value?.ownerId,
          value.value?.kugouStandardToken.isNotEmpty == true,
          value.value?.kugouBiCredential != null,
        ),
      ),
    );
    if (account.$1?.startsWith('kugou:') != true || account.$3) {
      return const SizedBox.shrink();
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(account.$2 ? '更新酷狗统计授权' : '验证酷狗官方功能'),
      subtitle: const Text('使用同一酷狗账号扫码，授权同步新播放的日周月统计'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        final owner = ref.read(platformAccountProvider).value;
        if (owner?.platform == MusicPlatform.kugou) {
          openKugouStandardAuthorization(context, owner!);
        }
      },
    );
  }
}

const _summaryPlaceholder = MusicSkeletonRows(
  count: 5,
  rowHeight: 31,
  artwork: false,
  animated: false,
);

Widget _summary(BuildContext _) => const _SyncSummary();

class _SyncSummary extends ConsumerWidget {
  const _SyncSummary();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(platformListeningSyncSummaryProvider)
      .when(
        loading: () => MusicSkeletonLoading(
          label: '酷狗同步状态',
          child: _summaryPlaceholder,
          onRetry: () => ref.invalidate(platformListeningSyncSummaryProvider),
        ),
        error: (_, _) => TextButton(
          onPressed: () => ref.invalidate(platformListeningSyncSummaryProvider),
          child: const Text('同步状态暂未读取，点击重试'),
        ),
        data: (state) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('已由酷狗读回确认：${state.verified} 项'),
            const SizedBox(height: 10),
            Text('平台已接收，等待确认：${state.accepted} 项'),
            const SizedBox(height: 10),
            Text('等待发送：${state.queued} 个事件'),
            const SizedBox(height: 10),
            Text(
              '播放历史 ${state.pendingHistory} 条，涉及 ${state.pendingSongs} 首歌；'
              '时长与统计事件 ${state.pendingSupporting} 条',
            ),
            const SizedBox(height: 10),
            const Text('实际收听满 15 秒后开始同步历史，切歌或暂停时也会立即尝试发送。'),
            const SizedBox(height: 10),
            Text('结果待核对：${state.uncertain} 项'),
            const SizedBox(height: 10),
            Text('平台明确拒绝：${state.rejected} 项'),
          ],
        ),
      );
}
