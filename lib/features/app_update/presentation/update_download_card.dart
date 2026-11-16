import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ring_download_sdk/ring_download_sdk.dart';

import '../../themes/beta_appearance.dart';
import '../../themes/music_typography.dart';
import '../app_update_providers.dart';
import 'apple_download_progress.dart';
import 'update_disclosure_card.dart';

/// Only this card subscribes to SDK telemetry. The sheet controls disclosure
/// independently, so changes in speed or download phase cannot reopen a panel.
class UpdateDownloadCard extends ConsumerWidget {
  const UpdateDownloadCard({
    required this.state,
    required this.expanded,
    this.onToggle,
    this.scrollController,
    this.scrollKey,
    this.afterDetails,
    super.key,
  });

  final AppUpdateState state;
  final bool expanded;
  final VoidCallback? onToggle;
  final ScrollController? scrollController;
  final Key? scrollKey;
  final Widget? afterDetails;

  @override
  Widget build(BuildContext context, WidgetRef ref) => UpdateDownloadCardView(
    state: state,
    expanded: expanded,
    onToggle: onToggle,
    scrollController: scrollController,
    scrollKey: scrollKey,
    afterDetails: afterDetails,
    statistics: ref.watch(appUpdateStatisticsProvider).asData?.value,
  );
}

/// Payload rates describe active transfers. A connected node alone does not
/// indicate that verified bytes are being received from P2P.
class UpdateDownloadCardView extends StatelessWidget {
  const UpdateDownloadCardView({
    required this.state,
    required this.expanded,
    this.statistics,
    this.onToggle,
    this.scrollController,
    this.scrollKey,
    this.afterDetails,
    super.key,
  });

  final AppUpdateState state;
  final bool expanded;
  final RingTransferStatistics? statistics;
  final VoidCallback? onToggle;
  final ScrollController? scrollController;
  final Key? scrollKey;
  final Widget? afterDetails;

  String _speed(double rate) => rate >= 1048576
      ? '${(rate / 1048576).toStringAsFixed(1)} MB/s'
      : '${(rate / 1024).toStringAsFixed(0)} KB/s';

  String _remaining(Duration? value) {
    if (value == null) return '剩余时间估算中';
    final seconds = (value.inMilliseconds / 1000).ceil();
    if (seconds < 60) return '预计剩余 ${seconds.clamp(1, 59)} 秒';
    if (seconds < 3600) return '预计剩余 ${(seconds / 60).ceil()} 分钟';
    return '预计剩余 ${(seconds / 3600).ceil()} 小时';
  }

  @override
  Widget build(BuildContext context) {
    final sample = statistics;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final blue = BetaAppearance.accent(theme.brightness);
    final active =
        state.phase == AppUpdatePhase.downloading &&
        sample?.state == RingDownloadState.transferring &&
        sample?.cancelling != true;
    final available = sample?.available == true;
    final receiving = active && available ? sample!.receivingNodes : 0;
    final verified =
        (sample?.peerVerifiedBytes ?? 0) + (sample?.seedVerifiedBytes ?? 0);
    final p2p = receiving > 0 && verified > 0;
    final paused = state.phase == AppUpdatePhase.paused;
    final verifying = state.phase == AppUpdatePhase.verifying;
    final prepared = state.downloadedPath != null;
    final stopping = paused && sample?.cancelling == true;
    final title = prepared
        ? '安装包已校验'
        : verifying
        ? '正在校验安装包'
        : stopping
        ? '正在暂停下载'
        : paused
        ? '下载已暂停'
        : state.phase == AppUpdatePhase.failed
        ? '下载暂未完成'
        : p2p
        ? 'P2P 协同下载'
        : active && available && sample!.connectedNodes > 0
        ? '节点已连接 · 等待数据'
        : active && available && sample!.connectingNodes > 0
        ? '服务器下载 · 节点连接中'
        : '正在下载更新';
    final tint = p2p ? BetaAppearance.success(theme.brightness) : blue;
    final rate = active && available ? _speed(sample!.bytesPerSecond) : null;
    final hint = prepared
        ? '安装仍需系统确认'
        : verifying
        ? '确认文件完整性后，再继续安装'
        : stopping
        ? '正在保存进度并结束连接'
        : paused
        ? '进度已保存，可继续下载'
        : state.phase == AppUpdatePhase.failed
        ? '下载进度已保留'
        : _remaining(active && available ? sample!.estimatedRemaining : null);
    return UpdateDisclosureCard(
      key: const ValueKey('update-download-card'),
      titleKey: const ValueKey('update-transfer-details-toggle'),
      radius: 20,
      fillOpacity: .48,
      onToggle: onToggle,
      scrollController: scrollController,
      scrollKey: scrollKey,
      title: Row(
        children: [
          Icon(
            prepared
                ? CupertinoIcons.checkmark_shield
                : verifying
                ? CupertinoIcons.shield
                : p2p
                ? Icons.hub_outlined
                : paused
                ? CupertinoIcons.pause_circle
                : CupertinoIcons.arrow_down_circle,
            color: tint,
            size: 19,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: MusicTypography.subheadlineSize,
                fontWeight: MusicTypography.titleWeight,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            state.progress == null
                ? '—'
                : '${(state.progress! * 100).round()}%',
            style: TextStyle(
              fontSize: MusicTypography.sectionTitleSize,
              color: scheme.onSurface,
              fontWeight: MusicTypography.titleWeight,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      body: expanded
          ? Padding(
              key: const ValueKey('update-transfer-details'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Show progress from saved file bytes and retain the renderer's
                  // first-frame behaviour when reopening the details.
                  AppleDownloadProgress(
                    key: const ValueKey('app-update-progress'),
                    showLabels: false,
                    receivedBytes: state.receivedBytes,
                    totalBytes: state.totalBytes,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        state.totalBytes > 0
                            ? '${formatDownloadBytes(state.receivedBytes)} / ${formatDownloadBytes(state.totalBytes)}'
                            : '已下载 ${formatDownloadBytes(state.receivedBytes)}',
                        style: TextStyle(
                          fontSize: MusicTypography.footnoteSize,
                          color: scheme.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (rate != null)
                        Text(
                          rate,
                          key: const ValueKey('update-download-speed'),
                          style: TextStyle(
                            fontSize: MusicTypography.footnoteSize,
                            color: scheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        hint,
                        style: TextStyle(
                          fontSize: MusicTypography.footnoteSize,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (active && available)
                        Text(
                          '$receiving 路正在接收',
                          style: TextStyle(
                            fontSize: MusicTypography.footnoteSize,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (available) ...[
                    _source(
                      context,
                      CupertinoIcons.cloud_download,
                      '服务器 HTTPS',
                      active ? sample!.httpsBytesPerSecond : 0,
                    ),
                    _source(
                      context,
                      Icons.hub_outlined,
                      '普通节点 · ${_receivingNodes(active ? sample : null, RingNodeSource.peer)} 路',
                      active ? sample!.peerBytesPerSecond : 0,
                    ),
                    _source(
                      context,
                      CupertinoIcons.leaf_arrow_circlepath,
                      '种子节点 · ${_receivingNodes(active ? sample : null, RingNodeSource.seed)} 路',
                      active ? sample!.seedBytesPerSecond : 0,
                    ),
                  ] else
                    Text(
                      '传输详情暂不可用',
                      style: TextStyle(
                        fontSize: MusicTypography.footnoteSize,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ?afterDetails,
                ],
              ),
            )
          : null,
    );
  }

  int _receivingNodes(RingTransferStatistics? sample, RingNodeSource source) =>
      sample?.nodes
          .where(
            (n) => n.source == source && n.state == RingNodeState.receiving,
          )
          .length ??
      0;

  Widget _source(
    BuildContext context,
    IconData icon,
    String label,
    double rate,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 15, color: scheme.onSurfaceVariant),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: MusicTypography.footnoteSize,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _speed(rate),
            style: TextStyle(
              fontSize: MusicTypography.footnoteSize,
              color: scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
