import '../../shared/widgets/beta_anchored_menu.dart';
import 'dart:async';
import '../../core/platform/windows_desktop.dart';
import '../../shared/widgets/apple_swipe_delete.dart';
import '../../shared/widgets/music_glass_segments.dart';
import '../music_platform/presentation/song_actions_sheet.dart';
import '../../shared/widgets/song_list_tools.dart';
import '../../shared/widgets/beta_content_insets.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/models/track.dart';
import '../../shared/widgets/beta_swipe_pages.dart';
import '../../shared/widgets/audio_resolving_wave.dart';
import '../app_update/presentation/apple_download_progress.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/beta_page_motion.dart';
import '../../shared/widgets/track_artwork.dart';
import '../music_platform/music_platform_providers.dart';
import '../music_platform/data/music_platform_api.dart';
import '../music_platform/presentation/platform_design.dart';
import '../music_platform/presentation/platform_feedback.dart';
import '../experience/presentation/editorial_widgets.dart';
import '../player/presentation/beta_playback_actions.dart';
import 'audio_downloads.dart';
import 'download_failure.dart';
import 'desktop_downloads_layout.dart';
import '../../shared/widgets/liquid_glass_sheet.dart';
import 'audio_download_quality.dart';
import 'audio_download_storage.dart';
import 'netease_download_source_picker.dart';
import '../../shared/widgets/music_notice.dart';
import '../../shared/widgets/music_list_footer.dart';
import '../themes/music_typography.dart';

Future<void> enqueueAudioDownload(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  await enqueueAudioDownloads(context, ref, [track]);
}

/// Every entry (single track and collection) goes through the same selection,
/// directory grant, and retained-account check before adding durable tasks.
Future<void> enqueueAudioDownloads(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {
  try {
    if (tracks.isEmpty) return;
    final account = ref.read(platformAccountProvider).value;
    final owner = account?.ownerId;
    if (owner == null) throw const MusicPlatformException('请先登录对应音乐平台');
    final selection = await chooseAudioDownloadSelection(context, tracks);
    if (!context.mounted || selection == null) return;
    final directory = await const AudioDownloadStorage().ensureDirectory();
    if (!context.mounted || directory == null) return;
    final current = ref.read(platformAccountProvider).value;
    if (current?.ownerId != owner || current?.token != account?.token) return;
    final manager = ref.read(audioDownloadManagerProvider);
    manager.enqueueAll(
      tracks,
      quality: selection.quality,
      downloadSource: selection.source,
    );
    showMusicNotice(
      context,
      icon: Icons.check_rounded,
      title: '已加入下载队列',
      message: '可在下载管理中查看',
    );
  } catch (e) {
    if (context.mounted) showPlatformFailure(context, e);
  }
}

void openAudioDownloads(BuildContext context, {bool downloadedOnly = false}) =>
    Navigator.of(context).push(
      betaContentRoute<void>(
        AudioDownloadsPage(downloadedOnly: downloadedOnly),
      ),
    );

/// Playback order is exactly the order visible under 已下载. A missing document
/// is reported before replacing the queue, never silently replaced by a CDN URL.
class AudioDownloadsPage extends ConsumerStatefulWidget {
  const AudioDownloadsPage({this.downloadedOnly = false, super.key});
  final bool downloadedOnly;
  @override
  ConsumerState<AudioDownloadsPage> createState() => _AudioDownloadsPageState();
}

class _AudioDownloadsPageState extends ConsumerState<AudioDownloadsPage>
    with WidgetsBindingObserver {
  late bool _downloaded = widget.downloadedOnly;
  bool _busy = false;
  DownloadFailure? _failureFilter;
  final _storage = const AudioDownloadStorage();
  AudioDownloadManager? _projectedManager;
  String? _projectedOwner;
  int? _projectedRevision;
  List<AudioDownloadTask> _completed = const [], _pending = const [];
  bool _revalidating = false;

  void _projectTasks(AudioDownloadManager manager, String? owner) {
    final revision = manager.collectionChanges.value;
    if (identical(manager, _projectedManager) &&
        _projectedOwner == owner &&
        _projectedRevision == revision) {
      return;
    }
    _projectedManager = manager;
    _projectedOwner = owner;
    _projectedRevision = revision;
    // A structural update partitions the account's snapshot once. Layout
    // changes, segment selections and byte progress reuse these two lists.
    _completed = [];
    _pending = [];
    for (final task in manager.tasks.reversed) {
      if (task.owner != owner) continue;
      if (task.phase == AudioDownloadPhase.completed ||
          task.phase == AudioDownloadPhase.corrupted) {
        _completed.add(task);
      } else {
        _pending.add(task);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _validateFiles());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _validateFiles());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _validateFiles();
  }

  Future<void> _validateFiles() async {
    if (!mounted || _revalidating) return;
    final owner = ref.read(platformAccountProvider).value?.ownerId;
    if (owner == null) return;
    _revalidating = true;
    try {
      await ref
          .read(audioDownloadManagerProvider)
          .revalidateCompletedFiles(owner: owner, readable: _storage.readable);
    } finally {
      _revalidating = false;
      if (mounted &&
          ref.read(platformAccountProvider).value?.ownerId != owner) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _validateFiles());
      }
    }
  }

  Future<void> _delete(
    AudioDownloadManager manager,
    AudioDownloadTask task,
  ) async {
    final complete = task.phase == AudioDownloadPhase.completed;
    final confirmed = await showLiquidGlassBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              complete ? '删除已下载的歌曲？' : '删除这条下载记录？',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(
              complete
                  ? '将删除“${task.track.title}”的下载文件及记录。'
                  : '“${task.track.title}”的下载记录将被移除。',
            ),
            const SizedBox(height: 20),
            if (isWindowsDesktop)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(sheet, false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFD21312),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(76, 42),
                    ),
                    onPressed: () => Navigator.pop(sheet, true),
                    child: const Text('删除'),
                  ),
                ],
              )
            else ...[
              BetaGlassButton(
                red: true,
                onPressed: () => Navigator.pop(sheet, true),
                child: const Text('删除'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(sheet, false),
                child: const Text('取消'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted ||
        confirmed != true ||
        ref.read(platformAccountProvider).value?.ownerId != task.owner) {
      return;
    }
    final current = manager.taskById(task.id);
    if (current == null) return;
    // Byte and progress updates replace the task object while the sheet is
    // open. The consent still applies to the same task and document, but a
    // newly published file requires its own file-deletion confirmation.
    if (current.phase == AudioDownloadPhase.saving ||
        current.uri != task.uri ||
        (!complete && current.phase == AudioDownloadPhase.completed)) {
      showPlatformFailure(
        context,
        const MusicPlatformException('下载状态已更新，请重新确认删除'),
      );
      return;
    }
    await _act(() async {
      if (current.phase == AudioDownloadPhase.completed) {
        await _storage.delete(current.uri);
      }
      if (manager.remove(task.id) && mounted) {
        showMusicNotice(
          context,
          icon: Icons.check_rounded,
          title: '已删除',
          message: '下载记录已更新',
        );
      }
    });
  }

  Future<void> _act(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } catch (e) {
      if (mounted) showPlatformFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play(List<AudioDownloadTask> tasks, {bool all = false}) =>
      _act(() async {
        final owner = ref.read(platformAccountProvider).value?.ownerId;
        final tracks = <Track>[];
        for (final task in tasks) {
          if (task.owner != owner) return;
          final valid = await _storage.readable(task.uri);
          ref
              .read(audioDownloadManagerProvider)
              .recordFileAvailability(task, valid);
          if (!valid) {
            throw MusicPlatformException(
              '“${task.track.title}”文件已被移动或授权失效，请重新授权或下载',
            );
          }
          tracks.add(downloadedPlaybackTrack(task));
        }
        if (!mounted ||
            tracks.isEmpty ||
            ref.read(platformAccountProvider).value?.ownerId != owner) {
          return;
        }
        await playBetaSelection(
          context,
          ref,
          tracks.first,
          playAll: all ? tracks : null,
        );
      });
  Future<void> _menu(AudioDownloadTask task) => showSongActions(
    context,
    ref,
    downloadedPlaybackTrack(task),
    prepareForQueue: () async {
      if (!await _storage.readable(task.uri)) {
        throw StateError('文件已被移动或授权失效，请重新授权');
      }
      return downloadedPlaybackTrack(task);
    },
    extras: [
      SongMenuExtraAction('播放', CupertinoIcons.play_fill, () => _play([task])),
      SongMenuExtraAction(
        '导出音乐文件',
        CupertinoIcons.share,
        () => _act(() => _storage.export(task.uri, task.track)),
      ),
      SongMenuExtraAction(
        '打开所在文件夹',
        CupertinoIcons.folder,
        () => _act(() => _storage.openDirectory(uri: task.uri)),
      ),
      if (isWindowsDesktop)
        SongMenuExtraAction(
          '删除下载文件',
          CupertinoIcons.delete,
          () => _delete(ref.read(audioDownloadManagerProvider), task),
        ),
    ],
  );

  Future<void> _batchMenu(
    BuildContext pageContext,
    AudioDownloadManager manager,
  ) async {
    final owner = ref.read(platformAccountProvider).value?.ownerId;
    final action = await showLiquidGlassBottomSheet<String>(
      context: pageContext,
      aboveMusicChrome: true,
      isScrollControlled: true,
      useSafeArea: true,
      borderRadius: const BorderRadius.all(Radius.circular(30)),
      builder: (sheet) => SafeArea(
        top: false,
        bottom: BetaContentInsets.bottomOf(sheet) == 0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('批量管理下载任务'),
              ),
              for (final item in [
                ('pause', '全部暂停'),
                ('resume', '全部继续'),
                ('retry', '重试失败任务'),
              ])
                ListTile(
                  title: Text(item.$2),
                  onTap: () => Navigator.pop(sheet, item.$1),
                ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('仅处理当前账号；已完成及正在保存的任务不受影响。'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        action == null ||
        owner != ref.read(platformAccountProvider).value?.ownerId) {
      return;
    }
    if (action != 'pause' && await _storage.ensureDirectory() == null) return;
    if (!mounted || owner != ref.read(platformAccountProvider).value?.ownerId) {
      return;
    }
    manager.manageBatch(
      action,
      matches: (t) =>
          action != 'retry' ||
          _failureFilter == null ||
          t.phase == AudioDownloadPhase.failed &&
              classifyDownloadFailure(t.error) == _failureFilter,
    );
  }

  @override
  Widget build(BuildContext context) {
    final manager = ref.watch(audioDownloadManagerProvider);
    final owner = ref.watch(platformAccountProvider).value?.ownerId;
    return PlatformPageFrame(
      settingsPage: !isWindowsDesktop,
      childOwnsSongList: isWindowsDesktop,
      title: '下载管理',
      child: ListenableBuilder(
        listenable: manager.collectionChanges,
        builder: (context, _) {
          if (manager.restoring) {
            return const PlatformFeedbackState(loading: true);
          }
          if (manager.restoreError != null) {
            return PlatformFeedbackState(
              message: '下载记录暂时无法读取',
              retry: () => ref.invalidate(audioDownloadManagerProvider),
            );
          }
          _projectTasks(manager, owner);
          final completed = _completed, pending = _pending;
          return Column(
            children: [
              Align(
                alignment: isWindowsDesktop
                    ? AlignmentDirectional.centerStart
                    : Alignment.center,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  child: isWindowsDesktop
                      ? DesktopDownloadSegments(
                          downloaded: _downloaded,
                          onChanged: (value) =>
                              setState(() => _downloaded = value),
                        )
                      : MusicGlassSegments<bool>(
                          groupValue: _downloaded,
                          children: const {
                            true: Padding(
                              padding: EdgeInsets.all(8),
                              child: Text('已下载'),
                            ),
                            false: Padding(
                              padding: EdgeInsets.all(8),
                              child: Text('下载任务'),
                            ),
                          },
                          onValueChanged: (value) {
                            if (value != null) {
                              setState(() => _downloaded = value);
                            }
                          },
                        ),
                ),
              ),
              Expanded(
                child: BetaSwipePages(
                  index: _downloaded ? 0 : 1,
                  length: 2,
                  onChanged: (index) {
                    if (_downloaded != (index == 0)) {
                      setState(() => _downloaded = index == 0);
                    }
                  },
                  itemBuilder: (context, index) => _list(
                    manager,
                    completed,
                    index == 0 ? completed : pending,
                    downloaded: index == 0,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _list(
    AudioDownloadManager manager,
    List<AudioDownloadTask> completed,
    List<AudioDownloadTask> visible, {
    required bool downloaded,
  }) => _taskList(
    manager,
    completed,
    downloaded || _failureFilter == null
        ? visible
        : visible
              .where(
                (task) =>
                    task.phase == AudioDownloadPhase.failed &&
                    classifyDownloadFailure(task.error) == _failureFilter,
              )
              .toList(),
    downloaded: downloaded,
  );

  Widget _desktopDownloadHeader(
    BuildContext context,
    AudioDownloadManager manager,
    List<AudioDownloadTask> completed, {
    required bool downloaded,
  }) {
    final colors = Theme.of(context).colorScheme;
    final playable = completed
        .where((task) => task.phase == AudioDownloadPhase.completed)
        .toList();
    final summary =
        '已下载 ${playable.length} 首'
        '${completed.length > playable.length ? ' · 含损坏文件' : ''}';
    final directoryActions = [
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
        onPressed: _busy ? null : () => _act(() => _storage.openDirectory()),
        icon: const Icon(Icons.folder_open_outlined, size: 18),
        label: const Text('打开目录'),
      ),
      TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
        onPressed: _busy
            ? null
            : () => _act(() async {
                await _storage.directory(choose: true);
              }),
        icon: const Icon(Icons.create_new_folder_outlined, size: 18),
        label: const Text('选择目录'),
      ),
    ];
    final commands = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!downloaded) ...[
          BetaAnchoredMenu<int>(
            tooltip: '筛选下载任务',
            value: (_failureFilter?.index ?? -1) + 1,
            values: List.generate(
              DownloadFailure.values.length + 1,
              (index) => index,
            ),
            label: (index) =>
                index == 0 ? '全部任务' : DownloadFailure.values[index - 1].label,
            minimumWidth: 134,
            matchTriggerWidth: true,
            onSelected: (index) => setState(() {
              _failureFilter = index == 0
                  ? null
                  : DownloadFailure.values[index - 1];
            }),
          ),
          SizedBox(
            height: 22,
            child: VerticalDivider(width: 16, color: colors.outlineVariant),
          ),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffe00000).withValues(alpha: .10),
              foregroundColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xffff6464)
                  : const Color(0xffc90000),
            ),
            onPressed: () => _batchMenu(context, manager),
            icon: const Icon(Icons.checklist_rounded, size: 18),
            label: const Text('批量管理'),
          ),
        ],
        ...directoryActions,
        if (downloaded)
          FilledButton.icon(
            key: const ValueKey('downloaded-play-all'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD21312),
              foregroundColor: Colors.white,
            ),
            onPressed: _busy || playable.isEmpty
                ? null
                : () => _play(playable, all: true),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('播放全部'),
          ),
      ],
    );
    final headingStyle = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (downloaded)
            OverflowBar(
              key: const ValueKey('download-actions-row'),
              spacing: 14,
              overflowSpacing: 8,
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.start,
              children: [
                Text(summary, style: Theme.of(context).textTheme.titleSmall),
                commands,
              ],
            )
          else
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Padding(padding: const EdgeInsets.all(8), child: commands),
            ),
          const SizedBox(height: 8),
          Text('更改目录只影响后续下载', style: headingStyle),
          const SizedBox(height: 16),
          DefaultTextStyle.merge(
            style: headingStyle ?? const TextStyle(),
            child: DesktopDownloadColumns(
              downloaded: downloaded,
              header: true,
              song: const Text('歌曲'),
              details: Text(downloaded ? '专辑' : '进度与状态'),
              quality: const Text('音质'),
              size: const Text('大小'),
              actions: const Text('操作'),
            ),
          ),
          const SizedBox(height: 10),
          const Divider(height: 1),
        ],
      ),
    );
  }

  Widget? _downloadTaskActions(
    AudioDownloadManager manager,
    AudioDownloadTask task,
  ) {
    final id = task.id;
    Widget cancel() => IconButton(
      tooltip: '取消下载',
      icon: const Icon(CupertinoIcons.xmark_circle, size: 18),
      onPressed: () => manager.cancel(id),
    );
    Widget retry({bool requireIdle = false}) => IconButton(
      tooltip: '重新下载',
      icon: const Icon(CupertinoIcons.arrow_clockwise, size: 18),
      onPressed: requireIdle && _busy
          ? null
          : () async {
              final folder = await _storage.ensureDirectory();
              if (folder != null && mounted) manager.retry(id);
            },
    );
    Widget withCancel(Widget primary) => isWindowsDesktop
        ? Row(mainAxisSize: MainAxisSize.min, children: [primary, cancel()])
        : primary;
    return switch (task.phase) {
      AudioDownloadPhase.completed => IconButton(
        tooltip: '下载文件操作',
        icon: const Icon(Icons.more_horiz_rounded),
        onPressed: _busy ? null : () => _menu(task),
      ),
      AudioDownloadPhase.corrupted => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          retry(requireIdle: true),
          IconButton(
            tooltip: '删除损坏记录',
            icon: const Icon(CupertinoIcons.delete, size: 18),
            onPressed: _busy ? null : () => _delete(manager, task),
          ),
        ],
      ),
      AudioDownloadPhase.awaitingSource => IconButton(
        tooltip: '选择下载音源',
        icon: const Icon(Icons.library_music_rounded, size: 18),
        onPressed: () async {
          final owner = ref.read(platformAccountProvider).value;
          final choice = await chooseNeteaseDownloadSource(context, task);
          if (!mounted || choice == null) return;
          final current = ref.read(platformAccountProvider).value;
          if (current?.ownerId != owner?.ownerId ||
              current?.token != owner?.token) {
            return;
          }
          manager.selectDownloadSource(id, choice);
        },
      ),
      AudioDownloadPhase.paused => withCancel(
        IconButton(
          tooltip: '继续下载',
          icon: const Icon(CupertinoIcons.play_fill, size: 18),
          onPressed: () => manager.resume(id),
        ),
      ),
      AudioDownloadPhase.downloading ||
      AudioDownloadPhase.resolving => withCancel(
        IconButton(
          tooltip: '暂停下载',
          icon: const Icon(CupertinoIcons.pause_fill, size: 18),
          onPressed: () => manager.pause(id),
        ),
      ),
      AudioDownloadPhase.queued => cancel(),
      AudioDownloadPhase.failed || AudioDownloadPhase.cancelled =>
        isWindowsDesktop
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  retry(),
                  IconButton(
                    tooltip: '删除下载记录',
                    icon: const Icon(CupertinoIcons.delete, size: 18),
                    onPressed: _busy ? null : () => _delete(manager, task),
                  ),
                ],
              )
            : retry(),
      AudioDownloadPhase.saving => null,
    };
  }

  Widget _taskList(
    AudioDownloadManager manager,
    List<AudioDownloadTask> completed,
    List<AudioDownloadTask> filtered, {
    required bool downloaded,
  }) => SongListTools(
    listId: 'downloads:$downloaded',
    child: CustomScrollView(
      key: PageStorageKey('audio-downloads-$downloaded'),
      slivers: [
        SliverToBoxAdapter(
          child: isWindowsDesktop
              ? _desktopDownloadHeader(
                  context,
                  manager,
                  completed,
                  downloaded: downloaded,
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!downloaded) ...[
                        BetaGlassButton(
                          label: '批量管理下载任务',
                          onPressed: () => _batchMenu(context, manager),
                          child: const Text('批量管理'),
                        ),
                        const SizedBox(height: 12),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              CupertinoButton(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                onPressed: () =>
                                    setState(() => _failureFilter = null),
                                child: Text(
                                  _failureFilter == null ? '✓ 全部任务' : '全部任务',
                                ),
                              ),
                              for (final kind in DownloadFailure.values)
                                CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  onPressed: () =>
                                      setState(() => _failureFilter = kind),
                                  child: Text(
                                    '${_failureFilter == kind ? '✓ ' : ''}${kind.label}',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isWindowsDesktop ? 510 : double.infinity,
                          ),
                          child: Row(
                            key: downloaded
                                ? const ValueKey('download-actions-row')
                                : null,
                            children: [
                              Expanded(
                                child: BetaGlassButton(
                                  key: downloaded
                                      ? const ValueKey('downloaded-play-all')
                                      : null,
                                  red: true,
                                  height: isWindowsDesktop ? 38 : 52,
                                  horizontalPadding: 5,
                                  loading: _busy,
                                  onPressed:
                                      completed.every(
                                            (t) =>
                                                t.phase !=
                                                AudioDownloadPhase.completed,
                                          ) ||
                                          _busy
                                      ? null
                                      : () => _play(
                                          completed
                                              .where(
                                                (t) =>
                                                    t.phase ==
                                                    AudioDownloadPhase
                                                        .completed,
                                              )
                                              .toList(),
                                          all: true,
                                        ),
                                  child: const Text(
                                    '播放全部',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: MusicTypography.footnoteSize,
                                      fontWeight: MusicTypography.bodyWeight,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: BetaGlassButton(
                                  label: '打开下载文件夹',
                                  height: isWindowsDesktop ? 38 : 52,
                                  horizontalPadding: 5,
                                  onPressed: _busy
                                      ? null
                                      : () => _act(
                                          () => _storage.openDirectory(),
                                        ),
                                  child: const Text(
                                    '打开目录',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: MusicTypography.footnoteSize,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: BetaGlassButton(
                                  label: '选择下载目录',
                                  height: isWindowsDesktop ? 38 : 52,
                                  horizontalPadding: 5,
                                  onPressed: _busy
                                      ? null
                                      : () => _act(() async {
                                          await _storage.directory(
                                            choose: true,
                                          );
                                        }),
                                  child: const Text(
                                    '选择目录',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: MusicTypography.footnoteSize,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '已下载 ${completed.where((task) => task.phase == AudioDownloadPhase.completed).length} 首'
                        '${completed.any((task) => task.phase == AudioDownloadPhase.corrupted) ? ' · 含损坏文件' : ''}'
                        ' · 更改目录只影响后续下载',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
        ),
        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: EditorialEmpty(
              downloaded
                  ? '还没有已下载的音乐。\n从歌曲更多菜单下载后，即可离线播放。'
                  : _failureFilter == null
                  ? '暂无下载任务'
                  : '该分类暂无失败任务',
            ),
          ),
        SliverList.builder(
          itemCount: filtered.length,
          itemBuilder: (context, index) => ListenableBuilder(
            listenable: manager.taskChanges(filtered[index].id),
            builder: (context, _) {
              final task =
                  manager.taskById(filtered[index].id) ?? filtered[index];
              final done = task.phase == AudioDownloadPhase.completed;
              final resolving = task.phase == AudioDownloadPhase.resolving;
              final active = task.phase == AudioDownloadPhase.downloading;
              final label = switch (task.phase) {
                AudioDownloadPhase.awaitingSource => '等待选择下载音源',
                AudioDownloadPhase.queued => '等待下载',
                AudioDownloadPhase.resolving => '正在解析音源',
                AudioDownloadPhase.downloading => '正在下载',
                AudioDownloadPhase.saving => '正在保存',
                AudioDownloadPhase.completed =>
                  '已下载 · ${formatDownloadBytes(task.received)}',
                AudioDownloadPhase.corrupted => '已损坏 · 原文件不可读取',
                AudioDownloadPhase.failed => task.error,
                AudioDownloadPhase.cancelled => '已取消',
                AudioDownloadPhase.paused =>
                  '已暂停 · ${formatDownloadBytes(task.received)}',
              };
              final onPlay = done && !_busy
                  ? () {
                      SongListTools.remember(context, task.track);
                      _play([task]);
                    }
                  : null;
              final actions = _downloadTaskActions(manager, task);
              final Widget row;
              if (isWindowsDesktop) {
                row = Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: DesktopDownloadRow(
                    task: task,
                    downloaded: downloaded,
                    stateLabel: task.phase == AudioDownloadPhase.paused
                        ? '已暂停'
                        : label,
                    actions: actions,
                    onPlay: onPlay,
                  ),
                );
              } else {
                final downloadStatus = [
                  if (task.track.audioOrigin case final origin?) origin.adapter,
                  if (task.requestedQuality case final quality?)
                    task.track.source == TrackSource.netease
                        ? quality.neteaseLabel
                        : quality.label,
                  label,
                ].join(' · ');
                row = Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: onPlay,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: TrackArtwork(
                            track: task.track,
                            width: 52,
                            height: 52,
                          ),
                        ),
                        title: Text(
                          task.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${task.track.artist}\n$downloadStatus'),
                        isThreeLine: true,
                        trailing: actions,
                      ),
                      if (resolving)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: AudioResolvingWave(),
                        ),
                      if (active ||
                          task.phase == AudioDownloadPhase.saving ||
                          task.phase == AudioDownloadPhase.paused)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: AppleDownloadProgress(
                            receivedBytes: task.received,
                            totalBytes: task.total,
                            semanticLabel: '音频下载进度',
                          ),
                        ),
                    ],
                  ),
                );
              }
              final content = done
                  ? SongListEntry(
                      track: task.track,
                      tracks: completed
                          .where((t) => t.phase == AudioDownloadPhase.completed)
                          .map((t) => t.track)
                          .toList(),
                      child: row,
                    )
                  : row;
              // Windows has visible row actions and a compact row height.
              if (isWindowsDesktop || task.phase == AudioDownloadPhase.saving) {
                return content;
              }
              return AppleSwipeDelete(
                key: ValueKey('download-dismiss-${task.id}'),
                onDelete: () => _delete(manager, task),
                child: content,
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (filtered.isNotEmpty) const MusicListEnd(),
              SizedBox(height: BetaContentInsets.musicBottomOf(context, 12)),
            ],
          ),
        ),
      ],
    ),
  );
}
