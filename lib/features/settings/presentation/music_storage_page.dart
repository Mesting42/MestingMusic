import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../core/cache/playback_disk_storage.dart';
import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../app_update/presentation/apple_download_progress.dart';
import '../../downloads/audio_downloads.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../themes/beta_appearance.dart';
import '../data/music_storage_report.dart';

String _storageBytes(int bytes) => bytes >= (1 << 30)
    ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
    : formatDownloadBytes(bytes);

class MusicStoragePage extends ConsumerStatefulWidget {
  const MusicStoragePage({super.key});

  @override
  ConsumerState<MusicStoragePage> createState() => _MusicStoragePageState();
}

class _MusicStoragePageState extends ConsumerState<MusicStoragePage> {
  String? _owner;
  MusicStorageReport? _report;
  int _scan = 0;
  bool _fresh = false;
  bool _failed = false;
  bool _busy = false;

  MusicStorageSnapshot get _snapshot =>
      MusicStorageSnapshot(ref.read(sharedPreferencesProvider));

  MusicStorageService get _storage => MusicStorageService(
    ref.read(audioDownloadManagerProvider),
    ref.read(audioHandlerProvider),
    () => ref.read(platformAccountProvider).value?.ownerId,
  );

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      platformAccountProvider.select((account) => account.value?.ownerId),
      (_, owner) {
        setState(() {
          _owner = owner;
          _report = _snapshot.read(owner);
          _fresh = false;
          _failed = false;
        });
        unawaited(_refresh());
      },
      fireImmediately: true,
    );
  }

  Future<void> _refresh({Set<MusicStorageCategory>? changed}) async {
    final owner = _owner;
    final scan = ++_scan;
    final storage = _storage;
    final snapshot = _snapshot;
    final previous = _report;
    MusicStorageReport report;
    try {
      report = await storage.report(
        owner,
        changed: changed,
        previous: previous,
      );
    } on Object {
      if (mounted && scan == _scan) setState(() => _failed = true);
      return;
    }
    if (!mounted || scan != _scan) return;
    setState(() {
      _report = report;
      _failed = false;
      if (changed == null || previous == null) _fresh = true;
    });
    if (report != previous) {
      try {
        await snapshot.save(owner, report);
      } on Object {
        // Retain the live report even when the optional snapshot cannot save.
      }
    }
  }

  Future<void> _run(
    Future<void> Function() operation, {
    Set<MusicStorageCategory>? changed,
  }) async {
    if (_busy) return;
    final owner = _owner;
    if (changed != null) _scan++; // Reject measurements started before cleanup.
    setState(() => _busy = true);
    try {
      await operation();
    } on Object catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted && owner == _owner && changed != null) {
        await _refresh(changed: changed);
        if (mounted && owner == _owner && !_fresh) unawaited(_refresh());
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm({
    required String title,
    required String message,
    required Future<void> Function() operation,
    required Set<MusicStorageCategory> changed,
  }) async {
    if (_busy) return;
    final owner = _owner;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (mounted && owner == _owner && confirmed == true) {
      await _run(operation, changed: changed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = _owner;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final destructiveInk = isWindowsDesktop
        ? BetaAppearance.systemRed(theme.brightness)
        : colors.error;
    final options = ref.watch(playbackDiskStorageProvider);
    final storage = _storage;
    Widget action(
      String label,
      IconData icon,
      VoidCallback? onTap, {
      Color? color,
    }) => ListTile(
      leading: _StorageIcon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      trailing: Icon(CupertinoIcons.chevron_right, size: 16, color: color),
      onTap: _busy ? null : onTap,
    );
    void clear(
      String label,
      String message,
      Future<void> Function() task,
      Set<MusicStorageCategory> changed,
    ) {
      unawaited(
        _confirm(
          title: label,
          message: message,
          operation: task,
          changed: changed,
        ),
      );
    }

    return PlatformPageFrame(
      title: '存储管理',
      headerInScroll: true,
      musicChrome: false,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          MediaQuery.paddingOf(context).top + 12,
          20,
          42,
        ),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              BetaGlassBackButton(
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              if (_failed)
                BetaGlassButton(
                  label: '重新统计存储',
                  width: 44,
                  height: 44,
                  onPressed: _busy ? null : () => unawaited(_refresh()),
                  child: const Icon(CupertinoIcons.arrow_clockwise, size: 19),
                ),
            ],
          ),
          const SizedBox(height: 22),
          Semantics(
            header: true,
            child: Text(
              '存储管理',
              style: theme.textTheme.headlineLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 22),
          _UsageSummary(
            report: _report,
            onDownloads: () => openAudioDownloads(context),
          ),
          if (_failed)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('存储用量暂未更新'),
            ),
          const SizedBox(height: 20),
          const _StorageSectionTitle('播放缓存上限'),
          _StorageGroup(
            children: [
              for (final mb in PlaybackDiskStorage.limitsMb)
                ListTile(
                  title: Text(mb < 1024 ? '$mb MB' : '${mb ~/ 1024} GB'),
                  selected: options.limitMb == mb,
                  trailing: options.limitMb == mb
                      ? const Icon(CupertinoIcons.check_mark)
                      : null,
                  onTap: _busy
                      ? null
                      : () => _run(() async {
                          await options.saveLimit(mb);
                          await ref
                              .read(audioHandlerProvider)
                              .maintainPlaybackCache();
                        }, changed: const {MusicStorageCategory.playback}),
                ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 8, 12, 20),
            child: Text('超过上限时优先清理较久未使用的播放缓存，当前播放文件暂时保留。'),
          ),
          const _StorageSectionTitle('缓存清理'),
          _StorageGroup(
            separators: true,
            children: [
              action(
                '清理所有可重建缓存',
                CupertinoIcons.trash,
                () => clear(
                  '清理所有可重建缓存？',
                  '清理浏览、图片、播放和临时缓存。已下载歌曲和歌词仍可离线使用。',
                  storage.clearRebuildable,
                  const {
                    MusicStorageCategory.network,
                    MusicStorageCategory.playback,
                    MusicStorageCategory.temporary,
                  },
                ),
                color: destructiveInk,
              ),
              action(
                '清理网络与图片缓存',
                CupertinoIcons.square_grid_2x2_fill,
                () => clear(
                  '清理网络与图片缓存？',
                  '下次浏览时会重新获取内容和封面。',
                  storage.clearNetwork,
                  const {MusicStorageCategory.network},
                ),
                color: destructiveInk,
              ),
              action(
                '清理播放缓存',
                CupertinoIcons.waveform,
                () => clear(
                  '清理播放缓存？',
                  '正在使用的文件会暂时保留。',
                  storage.clearPlayback,
                  const {MusicStorageCategory.playback},
                ),
                color: destructiveInk,
              ),
              action(
                '清理临时文件',
                CupertinoIcons.dot_radiowaves_left_right,
                () => clear(
                  '清理临时文件？',
                  '清理过期的分享和诊断文件。',
                  storage.clearTemporary,
                  const {MusicStorageCategory.temporary},
                ),
                color: destructiveInk,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _StorageSectionTitle('下载与自动缓存'),
          _StorageGroup(
            separators: true,
            children: [
              if (!isWindowsDesktop)
                ..._downloadPreferenceRows(
                  options,
                  busy: _busy,
                  save: (operation) => _run(operation),
                ),
              action(
                '检查并修复下载存储',
                CupertinoIcons.checkmark_shield,
                owner == null
                    ? null
                    : () => _run(() async {
                        final missing = await storage.repairDownloads(owner);
                        if (context.mounted) {
                          showMusicNotice(
                            context,
                            icon: CupertinoIcons.checkmark_shield,
                            title: '下载存储检查完成',
                            message: missing == 0
                                ? '已检查下载记录'
                                : '$missing 个文件不可读取，可在下载管理中重新授权或下载',
                          );
                        }
                      }, changed: const {MusicStorageCategory.downloads}),
              ),
              action(
                '删除全部已下载歌曲',
                CupertinoIcons.trash,
                owner == null
                    ? null
                    : () => _confirm(
                        title: '删除全部已下载歌曲？',
                        message: '会删除当前账号的下载文件及对应歌词。正在使用的文件会保留。',
                        changed: const {
                          MusicStorageCategory.downloads,
                          MusicStorageCategory.local,
                        },
                        operation: () async {
                          final result = await storage.deleteDownloads(owner);
                          if (context.mounted) {
                            showMusicNotice(
                              context,
                              icon: CupertinoIcons.trash,
                              title: '已删除 ${result.removed} 项',
                              message: result.remaining == 0
                                  ? '下载记录已更新'
                                  : '${result.remaining} 项仍保留，请在下载管理中查看',
                            );
                          }
                        },
                      ),
                color: destructiveInk,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// These controls edit preferences directly. The storage maintenance route
/// keeps its report, repair and confirmation lifecycle independent.
class DownloadStoragePreferences extends ConsumerStatefulWidget {
  const DownloadStoragePreferences({super.key});

  @override
  ConsumerState<DownloadStoragePreferences> createState() =>
      _DownloadStoragePreferencesState();
}

class _DownloadStoragePreferencesState
    extends ConsumerState<DownloadStoragePreferences> {
  bool _busy = false;

  Future<void> _save(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } on Object catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: _downloadPreferenceRows(
      ref.watch(playbackDiskStorageProvider),
      busy: _busy,
      save: _save,
    ),
  );
}

List<Widget> _downloadPreferenceRows(
  PlaybackDiskStorage options, {
  required bool busy,
  required Future<void> Function(Future<void> Function()) save,
}) => [
  BetaSwitchTile(
    desktopHoverColor: Colors.transparent,
    title: const Text('下载歌词'),
    subtitle: const Text('后续下载的歌曲会附带可用的离线歌词'),
    value: options.downloadLyrics,
    onChanged: busy
        ? null
        : (value) => save(() => options.saveDownloadLyrics(value)),
  ),
  BetaSwitchTile(
    desktopHoverColor: Colors.transparent,
    title: const Text('按播放次数自动缓存'),
    subtitle: const Text('同一账号常听的歌曲会复用播放缓存'),
    value: options.autoCache,
    onChanged: busy
        ? null
        : (value) => save(() => options.saveAutoCache(value)),
  ),
  if (options.autoCache)
    ListTile(
      title: const Text('触发次数'),
      trailing: DropdownButton<int>(
        value: options.threshold,
        items: [
          for (final number in PlaybackDiskStorage.thresholds)
            DropdownMenuItem(value: number, child: Text('$number 次')),
        ],
        onChanged: busy
            ? null
            : (value) {
                if (value != null) save(() => options.saveThreshold(value));
              },
      ),
    ),
];

class _UsageSummary extends StatelessWidget {
  const _UsageSummary({required this.report, required this.onDownloads});
  final MusicStorageReport? report;
  final VoidCallback onDownloads;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final usage = report;
    final deviceTotal = usage?.deviceTotal ?? 0;
    final available = usage?.deviceAvailable ?? 0;
    final used = (deviceTotal - available).clamp(0, deviceTotal);
    final reclaimable = usage == null
        ? null
        : usage.network + usage.playback + usage.temporary;
    final total = usage == null
        ? null
        : usage.downloads + (reclaimable ?? 0) + usage.local;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    String text(int? value) => value == null ? '—' : _storageBytes(value);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StorageCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MusicStorageDriveIcon(color: colors.onSurface, size: 26),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Mesting Music管理的内容', style: muted)),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                text(total),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: deviceTotal > 0 ? used / deviceTotal : 0,
                semanticsLabel: '设备已用空间比例',
                minHeight: 6,
                borderRadius: BorderRadius.circular(4),
                trackGap: 3,
                color: colors.primary,
                backgroundColor: colors.onSurface.withValues(alpha: .18),
                stopIndicatorColor: colors.primary,
                stopIndicatorRadius: 2,
              ),
              const SizedBox(height: 12),
              Text(
                '设备已使用 ${text(deviceTotal > 0 ? used : null)} · 可用 ${text(deviceTotal > 0 ? available : null)}',
                style: muted?.copyWith(fontSize: 12),
              ),
              const SizedBox(height: 14),
              Text(
                '可重新生成的缓存 ${text(reclaimable)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const _StorageSectionTitle('存储项目'),
        _StorageGroup(
          separators: true,
          children: [
            _UsageRow(
              '下载与离线歌词',
              CupertinoIcons.arrow_down_circle,
              usage?.downloads,
              onTap: onDownloads,
            ),
            _UsageRow(
              '网络与图片缓存',
              CupertinoIcons.square_grid_2x2_fill,
              usage?.network,
            ),
            _UsageRow('播放缓存', CupertinoIcons.waveform, usage?.playback),
            _UsageRow(
              '临时文件',
              CupertinoIcons.dot_radiowaves_left_right,
              usage?.temporary,
            ),
            _UsageRow('本地数据与索引', _driveIcon, usage?.local),
          ],
        ),
        if (usage != null && usage.unmeasuredDownloads > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${usage.unmeasuredDownloads} 项下载的大小暂不可读取',
              style: muted,
            ),
          ),
      ],
    );
  }
}

/// The settings entry and usage summary use the same storage-drive drawing.
class MusicStorageDriveIcon extends StatelessWidget {
  const MusicStorageDriveIcon({this.color, this.size = 20, super.key});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => _StorageIcon(
    _driveIcon,
    color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
    size: size,
  );
}

const _driveIcon = CupertinoIcons.tray;

/// Draw the drive and four-dot storage symbols with the same ink as the
/// adjacent system glyphs, including when the app is in high contrast.
class _StorageIcon extends StatelessWidget {
  const _StorageIcon(this.icon, {this.color, this.size = 24});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final drive = icon == _driveIcon;
    if (!drive && icon != CupertinoIcons.square_grid_2x2_fill) {
      return Icon(icon, color: color, size: size);
    }
    return CustomPaint(
      size: Size.square(size),
      painter: _StorageSymbol(
        drive: drive,
        ink: color ?? Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}

class _StorageSymbol extends CustomPainter {
  const _StorageSymbol({required this.drive, required this.ink});
  final bool drive;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()..color = ink;
    if (drive) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(
        Path()
          ..moveTo(2.6, 13.0)
          ..lineTo(5.6, 6.9)
          ..quadraticBezierTo(6.2, 5.4, 7.9, 5.4)
          ..lineTo(16.1, 5.4)
          ..quadraticBezierTo(17.8, 5.4, 18.4, 6.9)
          ..lineTo(21.4, 13.0),
        paint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(2, 11.8, 20, 7),
          const Radius.circular(3),
        ),
        paint,
      );
      paint.strokeWidth = 1.25;
      for (final x in [10.0, 13.0, 16.0, 19.0]) {
        canvas.drawLine(Offset(x, 14.5), Offset(x, 16.2), paint);
      }
    } else {
      for (final point in const [
        Offset(6, 6),
        Offset(18, 6),
        Offset(6, 18),
        Offset(18, 18),
      ]) {
        canvas.drawCircle(point, 4.6, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StorageSymbol oldDelegate) =>
      drive != oldDelegate.drive || ink != oldDelegate.ink;
}

class _StorageSectionTitle extends StatelessWidget {
  const _StorageSectionTitle(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.padding, required this.child});
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    borderRadius: BorderRadius.circular(28),
    clipBehavior: Clip.antiAlias,
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(padding: padding, child: child),
  );
}

class _StorageGroup extends StatelessWidget {
  const _StorageGroup({required this.children, this.separators = false});
  final List<Widget> children;
  final bool separators;

  @override
  Widget build(BuildContext context) => _StorageCard(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[
          if (separators && index > 0)
            const Divider(indent: 16, endIndent: 16, height: 1),
          child,
        ],
      ],
    ),
  );
}

class _UsageRow extends StatelessWidget {
  const _UsageRow(this.name, this.icon, this.bytes, {this.onTap});
  final String name;
  final IconData icon;
  final int? bytes;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final measured = bytes;
    return ListTile(
      leading: _StorageIcon(icon, color: theme.colorScheme.error),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
      trailing: Text(
        measured == null ? '—' : _storageBytes(measured),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: onTap,
    );
  }
}
