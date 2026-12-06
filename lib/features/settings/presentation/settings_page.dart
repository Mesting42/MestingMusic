import '../../lyrics/presentation/lyric_display_settings.dart';
import 'package:flutter/cupertino.dart';
import '../../../shared/widgets/apple_settings.dart';
import 'playback_preferences_page.dart';
import 'music_storage_page.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../music_platform/qishui/qishui_signer_settings_page.dart';
import '../../music_platform/qishui/qishui_providers.dart';
import '../../music_platform/qishui/qishui_account_page.dart';
import 'music_network_diagnostics_page.dart';
import '../../../shared/widgets/artwork_scroll_frontier.dart';
import '../../music_platform/presentation/platform_account_page.dart';
import '../../music_platform/presentation/platform_login_options_page.dart';
import '../../auth/presentation/beta_login_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/platform/distribution_channel.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/guest_platform.dart';
import '../../app_update/app_update_providers.dart';
import '../../app_update/domain/app_update_models.dart';
import '../../app_update/presentation/app_update_sheet.dart';
import '../../app_update/presentation/release_history_page.dart';
import '../../themes/music_theme_tokens.dart';
import '../../themes/theme_gallery_page.dart';
import '../../../shared/widgets/mesting_loading_indicator.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_control_material.dart';
import '../../auth/presentation/beta_onboarding_page.dart';
import '../../auth/presentation/beta_welcome_page.dart';
import 'haptic_settings_page.dart';
import '../../notifications/notification_pages.dart';
import 'frame_diagnostics_page.dart';
import '../../music_platform/listening_sync_page.dart';
import 'music_equalizer_page.dart';
import 'music_sleep_timer_sheet.dart';
import '../../music_platform/presentation/music_effects_page.dart';
import '../../music_platform/platform_backend_providers.dart';
import '../../music_platform/netease/netease_playback_settings_page.dart';
import '../../themes/music_typography.dart';
import '../../themes/glass_rendering_mode.dart';
import '../../themes/theme_pack/theme_pack.dart';

/// Guests and signed-in users use the same settings location for a catalogue.
final embeddedPersonalSettingsProvider = Provider<bool>(
  (ref) =>
      DistributionChannel.isBeta &&
      !ref.watch(qishuiNavigationProvider) &&
      ref.watch(activeGuestPlatformProvider) != MusicPlatform.qishui,
);

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final beta = DistributionChannel.isBeta;
    return AppleSettingsScope(
      child: CustomScrollView(
        physics: const ArtworkFrontierPhysics(parent: BouncingScrollPhysics()),
        // Groups construct several rows together. Avoid building a group before
        // it approaches the viewport on the first settings frame.
        cacheExtent: beta ? 0 : null,
        slivers: [
          SettingsSectionsSliver(
            top: MediaQuery.paddingOf(context).top + 12,
            bottom: beta
                ? 210 +
                      MediaQuery.viewPaddingOf(context).bottom +
                      2 *
                          (MediaQuery.textScalerOf(context).scale(24) - 24)
                              .clamp(0, 28)
                : 42,
          ),
        ],
      ),
    );
  }

  static String _updateSubtitle(
    AsyncValue<AppVersionInfo> version,
    AppUpdateState update,
  ) {
    if (update.phase == AppUpdatePhase.checking) return '';
    if (update.phase == AppUpdatePhase.downloading) {
      return '正在下载新版本 ${((update.progress ?? 0) * 100).round()}%';
    }
    if (update.phase == AppUpdatePhase.verifying) return '下载完成，正在校验安装包';
    if (update.phase == AppUpdatePhase.paused ||
        (update.phase == AppUpdatePhase.failed && update.receivedBytes > 0)) {
      return '新版本已下载 ${((update.progress ?? 0) * 100).round()}%，点击继续';
    }
    if (update.phase == AppUpdatePhase.readyToInstall ||
        update.phase == AppUpdatePhase.permissionRequired) {
      return '新版本已下载完成，点击继续安装';
    }
    if (update.phase == AppUpdatePhase.available && update.manifest != null) {
      return '发现新版本 v${update.manifest!.versionName}，点击查看';
    }
    return version.when(
      data: (value) => '当前版本 v${value.versionName} · 点击检查',
      loading: () => '',
      error: (_, _) => '点击检查最新版本',
    );
  }

  static Future<void> _checkForUpdates(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final result = await ref
        .read(appUpdateControllerProvider.notifier)
        .check(manual: true);
    if (!context.mounted) return;
    if (result?.updateAvailable == true) {
      await showAppUpdateSheet(context);
      return;
    }
    final state = ref.read(appUpdateControllerProvider);
    if (state.phase == AppUpdatePhase.upToDate) {
      showMusicNotice(context, icon: null, title: '已是最新版本', message: '');
      return;
    }
    showMusicNotice(
      context,
      icon: Icons.error_outline_rounded,
      title: '检查更新失败',
      message: state.errorMessage ?? '请稍后重试',
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_SettingsSectionLabel(title), child],
  );
}

/// Both entry points render the same grouped options and detail routes.
class SettingsSectionsSliver extends ConsumerWidget {
  const SettingsSectionsSliver({
    this.embedded = false,
    this.top = 0,
    this.bottom = 0,
    super.key,
  });

  final bool embedded;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beta = DistributionChannel.isBeta;
    final sections = <Widget>[
      if (!embedded) const _SettingsHeader(),
      const _SettingsAppearanceSection(),
      if (beta)
        const _SettingsGroup(
          title: '玻璃效果',
          child: _SettingsSurface(child: GlassRenderingModeSettings()),
        ),
      _SettingsAccountSection(
        loginRedirect: embedded ? '/profile' : '/music/settings',
      ),
      if (beta && !embedded && ref.watch(qishuiNavigationProvider))
        const _SettingsQishuiSection(),
      if (beta) const _SettingsPlaybackSection(),
      const _SettingsAboutSection(),
    ];
    final list = SliverPadding(
      padding: EdgeInsets.fromLTRB(16, top, 16, bottom),
      sliver: SliverList.builder(
        itemCount: sections.length,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.only(
            bottom: index == sections.length - 1
                ? 0
                : !embedded && index == 0
                ? 24
                : 18,
          ),
          child: sections[index],
        ),
      ),
    );
    return embedded
        ? AppleSettingsScope(paintBackdrop: false, child: list)
        : list;
  }
}

class _SettingsAppearanceSection extends ConsumerWidget {
  const _SettingsAppearanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showNotifications = !ref.watch(qishuiNavigationProvider);
    return _SettingsGroup(
      title: '外观',
      child: _SettingsSurface(
        child: Column(
          children: [
            _SettingsTile(
              key: const ValueKey('settings-theme'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.paintbrush
                  : Icons.palette_outlined),
              iconColor: const Color(0xFF745CC7),
              title: '装扮',
              subtitle: DistributionChannel.isBeta
                  ? '个人页特效、播放器、背景与进度条'
                  : '皮肤、IP 主题、图标与启动页',
              highlighted: true,
              onTap: () => showDressUpCenterSheet(context),
            ),
            if (DistributionChannel.isBeta)
              _SettingsTile(
                key: const ValueKey('settings-haptics'),
                icon: (DistributionChannel.isBeta
                    ? CupertinoIcons.hand_draw
                    : Icons.vibration_rounded),
                iconColor: const Color(0xFF527FD3),
                title: '震动与触感',
                subtitle: '关键操作反馈、强度与体验',
                onTap: () => Navigator.of(
                  context,
                  rootNavigator: true,
                ).push(betaEntryRoute<void>(const HapticSettingsPage())),
              ),
            if (DistributionChannel.isBeta && showNotifications) ...[
              const _SettingsDivider(),
              _SettingsTile(
                key: const ValueKey('settings-notifications'),
                icon: (DistributionChannel.isBeta
                    ? CupertinoIcons.bell
                    : Icons.notifications_none_rounded),
                iconColor: const Color(0xFF527FD3),
                title: '消息与通知',
                subtitle: '网易云、酷狗消息与分类提醒',
                onTap: () => Navigator.of(context).push(
                  betaEntryRoute<void>(const MusicNotificationSettingsPage()),
                ),
              ),
            ],
            if (DistributionChannel.isBeta) const _SettingsDivider(),
          ],
        ),
      ),
    );
  }
}

class _SettingsAccountSection extends ConsumerWidget {
  const _SettingsAccountSection({required this.loginRedirect});

  final String loginRedirect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(
      platformAccountProvider.select((account) => account.value?.platform),
    );
    final qishui = ref.watch(usesQishuiProvider);
    final netease = ref.watch(usesNeteaseProvider);
    return _SettingsGroup(
      title: DistributionChannel.isBeta ? '账号与同步' : '账号',
      child: _SettingsSurface(
        child: Column(
          children: [
            _SettingsTile(
              key: const ValueKey('settings-account-management'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.person_crop_circle
                  : Icons.manage_accounts_outlined),
              iconColor: const Color(0xFF527FD3),
              title: '账号管理',
              subtitle: platform == null
                  ? '登录音乐平台，管理当前账号'
                  : '${platform.label}账号 · 已登录',
              onTap: () => platform == null
                  ? openBetaLogin(context, redirect: loginRedirect)
                  : Navigator.of(context).push(
                      betaEntryRoute<void>(
                        PlatformAccountPage(platform: platform),
                      ),
                    ),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.arrow_right_arrow_left
                  : Icons.swap_horiz_rounded),
              iconColor: const Color(0xFF527FD3),
              title: '切换音乐平台',
              subtitle: '分别保留各音乐平台的登录与播放记录',
              onTap: () => openMusicPlatformSwitch(context),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.cloud
                  : Icons.cloud_sync_outlined),
              iconColor: const Color(0xFF527FD3),
              title: qishui
                  ? '汽水账号资料'
                  : netease
                  ? '网易云播放与同步'
                  : '酷狗播放同步',
              subtitle: qishui ? '查看汽水账号资料与登录状态' : '播放历史、真实听歌时长与同步状态',
              onTap: () => Navigator.of(context).push(
                betaEntryRoute<void>(
                  ref.read(usesQishuiProvider)
                      ? const QishuiAccountPage()
                      : ref.read(usesNeteaseProvider)
                      ? const NeteasePlaybackSettingsPage()
                      : const ListeningSyncPage(),
                ),
              ),
            ),
            const _SettingsDivider(),
          ],
        ),
      ),
    );
  }
}

class _SettingsQishuiSection extends StatelessWidget {
  const _SettingsQishuiSection();

  @override
  Widget build(BuildContext context) {
    return _SettingsGroup(
      title: '汽水音乐',
      child: _SettingsSurface(
        child: _SettingsTile(
          key: const ValueKey('settings-qishui-signer'),
          icon: (DistributionChannel.isBeta
              ? CupertinoIcons.lock
              : Icons.key_rounded),
          iconColor: const Color(0xFF527FD3),
          title: '汽水签名服务',
          subtitle: '自建助手地址、访问令牌与连接测试',
          onTap: () => Navigator.of(
            context,
            rootNavigator: true,
          ).push(betaEntryRoute<void>(const QishuiSignerSettingsPage())),
        ),
      ),
    );
  }
}

class _SettingsPlaybackSection extends ConsumerWidget {
  const _SettingsPlaybackSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qishui = ref.watch(usesQishuiProvider);
    final netease = ref.watch(usesNeteaseProvider);
    return _SettingsGroup(
      title: '播放',
      child: _SettingsSurface(
        child: Column(
          children: [
            _SettingsTile(
              key: const ValueKey('settings-playback-preferences'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.play_circle
                  : Icons.high_quality_outlined),
              iconColor: const Color(0xFF527FD3),
              title: '播放设置',
              subtitle: '默认最高可用音质、音质偏好与播放顺序',
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(betaEntryRoute<void>(const PlaybackPreferencesPage())),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-lyric-display'),
              icon: Icons.lyrics_outlined,
              iconColor: const Color(0xFF527FD3),
              title: '歌词显示',
              subtitle: '字号与样式',
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(betaEntryRoute<void>(const LyricDisplaySettingsPage())),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-downloads'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.arrow_down_circle
                  : Icons.download_outlined),
              iconColor: const Color(0xFF527FD3),
              title: '下载管理',
              subtitle: '下载任务、已下载歌曲与当前进度',
              onTap: () => openAudioDownloads(context),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-storage-management'),
              icon: Icons.storage_rounded,
              iconColor: const Color(0xFF527FD3),
              title: '存储管理',
              subtitle: '占用统计、缓存清理与下载修复',
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(betaEntryRoute<void>(const MusicStoragePage())),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-equalizer'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.slider_horizontal_3
                  : Icons.graphic_eq_rounded),
              iconColor: const Color(0xFF527FD3),
              title: '本地均衡器',
              subtitle: '频段增益、预设与自定义声音',
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(betaEntryRoute<void>(const MusicEqualizerPage())),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-effects'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.waveform
                  : Icons.surround_sound_outlined),
              iconColor: const Color(0xFF527FD3),
              title: '音效',
              subtitle: qishui
                  ? '汽水官版音效与账号权益'
                  : netease
                  ? '酷狗音效副本与网易云官方预设'
                  : '社区、耳机与明星音效',
              onTap: () => Navigator.of(
                context,
                rootNavigator: true,
              ).push(betaEntryRoute<void>(const MusicEffectsPage())),
            ),
            const _SettingsDivider(),
            _SettingsTile(
              key: const ValueKey('settings-sleep-timer'),
              icon: (DistributionChannel.isBeta
                  ? CupertinoIcons.moon
                  : Icons.bedtime_outlined),
              iconColor: const Color(0xFF527FD3),
              title: '定时关闭',
              subtitle: '倒计时或播完当前歌曲后停止',
              onTap: () => showMusicSleepTimer(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}

/// Diagnostic collection keeps its existing system and consent flows. Only
/// the entry points move out of the everyday settings group.
class _DeveloperOptionsPage extends StatelessWidget {
  const _DeveloperOptionsPage();

  @override
  Widget build(BuildContext context) => AppleSettingsPage(
    title: '开发者选项',
    wrapMusicLayout: true,
    child: ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        160 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        _SettingsSurface(
          child: Column(
            children: [
              _SettingsTile(
                key: const ValueKey('settings-network-diagnostics'),
                icon: CupertinoIcons.wifi,
                iconColor: const Color(0xFF527FD3),
                title: '连接与播放诊断',
                subtitle: '查看本次启动的连接结果并复制记录',
                onTap: () => Navigator.of(context).push(
                  betaEntryRoute<void>(const MusicNetworkDiagnosticsPage()),
                ),
              ),
              const _SettingsDivider(),
              _SettingsTile(
                key: const ValueKey('settings-frame-diagnostics'),
                icon: CupertinoIcons.speedometer,
                iconColor: const Color(0xFF527FD3),
                title: '流畅度诊断',
                subtitle: '采集页面切换与底部控件的逐帧耗时',
                onTap: () => Navigator.of(
                  context,
                ).push(betaEntryRoute<void>(const FrameDiagnosticsPage())),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SettingsAboutSection extends StatelessWidget {
  const _SettingsAboutSection();

  @override
  Widget build(BuildContext context) {
    return _SettingsGroup(
      title: DistributionChannel.isBeta ? '关于与更新' : '应用',
      child: _SettingsSurface(
        child: Column(
          children: [
            if (DistributionChannel.isBeta) ...[
              _SettingsTile(
                key: const ValueKey('settings-developer-options'),
                icon: CupertinoIcons.hammer,
                iconColor: const Color(0xFF527FD3),
                title: '开发者选项',
                subtitle: '连接、播放与流畅度诊断',
                onTap: () => Navigator.of(
                  context,
                ).push(betaEntryRoute<void>(const _DeveloperOptionsPage())),
              ),
              const _SettingsDivider(),
            ],
            const _SettingsUpdateTile(),
            const _SettingsDivider(),
            if (DistributionChannel.isBeta) ...[
              _SettingsTile(
                key: const ValueKey('settings-release-history'),
                icon: (DistributionChannel.isBeta
                    ? CupertinoIcons.clock
                    : Icons.history_rounded),
                iconColor: const Color(0xFF4A86D8),
                title: '更新说明',
                subtitle: '查看本次更新与历史版本内容',
                onTap: () => Navigator.of(
                  context,
                ).push(betaEntryRoute<void>(const MusicReleaseHistoryPage())),
              ),
              const _SettingsDivider(),
            ],
            if (DistributionChannel.isBeta)
              _SettingsTile(
                key: const ValueKey('settings-guide'),
                icon: (DistributionChannel.isBeta
                    ? CupertinoIcons.book
                    : Icons.auto_stories_outlined),
                iconColor: const Color(0xFFDE5757),
                title: '使用指南',
                subtitle: '重新探索 Mesting Music 的操作与外观',
                // The tour covers the shell, including its floating
                // controls. System SafeArea cannot reserve app chrome.
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  betaEntryRoute(
                    Builder(
                      builder: (guideContext) => BetaOnboardingPage(
                        replay: true,
                        onFinish: () => Navigator.of(guideContext).pop(),
                      ),
                    ),
                  ),
                ),
              ),

            if (DistributionChannel.isBeta) ...[
              const _SettingsDivider(),
              _SettingsTile(
                key: const ValueKey('settings-open-source'),
                icon: Icons.description_outlined,
                iconColor: const Color(0xFF6F83D8),
                title: '开源许可与致谢',
                subtitle: '查看依赖许可与开源项目',
                // Legal attribution belongs to settings, keeping every
                // dedicated login method focused on authentication.
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Mesting Music',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader();

  Widget _backButton(BuildContext context) {
    final button = BetaGlassBackButton(
      key: const ValueKey('settings-back'),
      onPressed: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/profile');
        }
      },
    );
    // A neutral settings background has no image detail for this control to
    // refract. Let the actual custom artwork theme retain its live backing.
    return hasBikiniTheme(context)
        ? button
        : BetaControlMaterial.uniform(forAllModes: true, child: button);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.musicThemeTokens;
    return Row(
      children: [
        _backButton(context),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '设置',
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: DistributionChannel.isBeta
                      ? 34
                      : MusicTypography.titleSize,
                  height: 1.05,
                  fontWeight: MusicTypography.titleWeight,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                '外观、播放、账号与应用偏好',
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: MusicTypography.smallCaptionSize,
                  fontWeight: MusicTypography.bodyWeight,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  const _SettingsSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, bottom: 7),
      child: Text(
        label,
        style: TextStyle(
          color: context.musicThemeTokens.textPrimary,
          fontSize: MusicTypography.captionSize,
          fontWeight: MusicTypography.bodyWeight,
        ),
      ),
    );
  }
}

/// A saved app-wide rendering choice. The shared inherited scope updates
/// existing routes, so changing material does not recreate their controllers.
class GlassRenderingModeSettings extends ConsumerWidget {
  const GlassRenderingModeSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(glassRenderingModeProvider);
    Future<void> select(GlassRenderingMode mode) async {
      try {
        await ref.read(glassRenderingModeProvider.notifier).select(mode);
      } catch (_) {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline_rounded,
            title: '玻璃效果模式未保存，请重试',
            message: '',
          );
        }
      }
    }

    return _SettingsSurface(
      child: Column(
        children: [
          for (final mode in GlassRenderingMode.values) ...[
            if (mode != GlassRenderingMode.values.first)
              const _SettingsDivider(),
            Semantics(
              checked: selected == mode,
              inMutuallyExclusiveGroup: true,
              child: AppleSettingsRow(
                key: ValueKey('glass-rendering-mode-${mode.id}'),
                leading: Icon(switch (mode) {
                  GlassRenderingMode.performance => CupertinoIcons.speedometer,
                  GlassRenderingMode.fullGlass => Icons.blur_on_rounded,
                  GlassRenderingMode.adaptive => Icons.auto_awesome_rounded,
                }),
                title: Text(mode.label),
                subtitle: Text(mode.description),
                selected: selected == mode,
                trailing: selected == mode
                    ? Icon(
                        CupertinoIcons.check_mark,
                        color: Theme.of(context).colorScheme.primary,
                      )
                    : const SizedBox(width: 24),
                onTap: () => select(mode),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingsSurface extends StatelessWidget {
  const _SettingsSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.musicThemeTokens;
    if (DistributionChannel.isBeta) return AppleSettingsGroup(child: child);
    return ClipRRect(
      borderRadius: BorderRadius.circular(23),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.glassStrong,
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: tokens.borderStrong),
          boxShadow: [
            BoxShadow(
              color: tokens.shadow.withValues(alpha: .52),
              blurRadius: 22,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.highlighted = false,
    this.loading = false,
    super.key,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool highlighted;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final tokens = context.musicThemeTokens;
    if (DistributionChannel.isBeta) {
      return AppleSettingsRow(
        leading: AppleSettingsIcon(icon, color: iconColor),
        title: Text(title),
        subtitle: subtitle.isEmpty ? null : Text(subtitle),
        trailing: loading
            ? const MestingLoadingIndicator(
                key: ValueKey('settings-tile-loading-animation'),
                size: 26,
                semanticLabel: '正在读取版本信息',
              )
            : null,
        onTap: onTap,
      );
    }
    final content = Container(
      constraints: const BoxConstraints(minHeight: 76),
      padding: const EdgeInsets.fromLTRB(15, 12, 13, 12),
      decoration: highlighted
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  iconColor.withValues(alpha: .15),
                  tokens.glassSubtle.withValues(alpha: .4),
                ],
              ),
            )
          : null,
      child: Row(
        children: [
          Container(
            width: 45,
            height: 45,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: .13),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: iconColor.withValues(alpha: .13)),
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: MusicTypography.subheadlineSize,
                    fontWeight: MusicTypography.bodyWeight,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: MusicTypography.smallCaptionSize,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (loading)
            const MestingLoadingIndicator(
              key: ValueKey('settings-tile-loading-animation'),
              size: 30,
              semanticLabel: '正在读取版本信息',
            )
          else if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              color: tokens.textMuted,
              size: 23,
            ),
        ],
      ),
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: DistributionChannel.isBeta ? 60 : 73),
      child: Divider(
        height: 1,
        thickness: .7,
        color: context.musicThemeTokens.border,
      ),
    );
  }
}

/// Only the update row observes download/check progress. The settings page
/// and its scrolling groups do not rebuild for each progress publication.
class _SettingsUpdateTile extends ConsumerWidget {
  const _SettingsUpdateTile();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(appVersionProvider);
    final update = ref.watch(appUpdateControllerProvider);
    return _SettingsTile(
      key: const ValueKey('settings-check-update'),
      icon: CupertinoIcons.arrow_down_circle,
      iconColor: const Color(0xFF4A86D8),
      title: '版本更新',
      subtitle: SettingsPage._updateSubtitle(version, update),
      loading: update.phase == AppUpdatePhase.checking,
      highlighted: update.phase == AppUpdatePhase.available,
      onTap: DistributionChannel.isBeta
          ? () => checkForUpdatesAndShowSheet(context, ref)
          : update.busy
          ? null
          : () => SettingsPage._checkForUpdates(context, ref),
    );
  }
}
