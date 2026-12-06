import 'platform_app_icon.dart';
import 'platform_sign_out.dart';
import '../qishui/qishui_login_page.dart';
import 'dart:async';
import 'package:go_router/go_router.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_glass_scroll_body.dart';
import '../../../shared/widgets/beta_control_material.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../core/performance/frame_timing_probe.dart';
import '../../../core/security/credential_failure.dart';
import '../../auth/presentation/beta_welcome_page.dart';
import '../../auth/presentation/entry_glass.dart';
import '../../../core/platform/distribution_channel.dart';
import '../domain/platform_session.dart';
import '../guest_platform.dart';
import '../music_platform_providers.dart';
import 'platform_display_snapshots.dart';
import 'platform_home_visit.dart';
import '../netease/netease_login.dart';
import 'platform_account_page.dart';
import '../../themes/music_typography.dart';
import '../../themes/glass_interaction.dart';

/// Each option opens the same dedicated authentication route from any caller.
class PlatformLoginOptionsPage extends StatelessWidget {
  const PlatformLoginOptionsPage({
    required this.platform,
    this.retainCurrentPlatform = false,
    super.key,
  });
  final bool retainCurrentPlatform;
  final MusicPlatform platform;

  static const _kugouMethods = [
    (PlatformLoginMethod.phone, '手机号登录', Icons.phone_iphone_rounded),
    (PlatformLoginMethod.kugouQr, '酷狗扫码登录', Icons.qr_code_scanner_rounded),
    (PlatformLoginMethod.wechatQr, '微信扫码登录', Icons.qr_code_scanner_rounded),
    (PlatformLoginMethod.qqQr, 'QQ 扫码登录', Icons.qr_code_scanner_rounded),
  ];

  Future<void> _open(BuildContext context, Widget page) async {
    final result = await Navigator.of(context).push<bool>(betaEntryRoute(page));
    if (result == true && context.mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final options = switch (platform) {
      MusicPlatform.kugou => [
        for (final (method, label, icon) in _kugouMethods)
          (
            label: label,
            leading: switch (method) {
              PlatformLoginMethod.wechatQr => _brandIcon('wechat', primary),
              PlatformLoginMethod.qqQr => _brandIcon('qq', primary),
              _ => Icon(icon, color: primary, size: 22),
            },
            page: PlatformAccountPage(
              initialMethod: method,
              loginOnly: true,
              retainCurrentPlatform: retainCurrentPlatform,
            ),
          ),
      ],
      MusicPlatform.netease => [
        for (final method in NeteaseLoginMethod.values)
          (
            label: method.label,
            leading: Icon(
              switch (method) {
                NeteaseLoginMethod.qr => Icons.qr_code_scanner_rounded,
                NeteaseLoginMethod.sms => Icons.phone_iphone_rounded,
                NeteaseLoginMethod.phonePassword => Icons.lock_outline_rounded,
                NeteaseLoginMethod.email => Icons.mail_outline_rounded,
              },
              color: primary,
              size: 22,
            ),
            page: PlatformAccountPage(
              platform: platform,
              neteaseMethod: method,
              loginOnly: true,
              retainCurrentPlatform: retainCurrentPlatform,
            ),
          ),
      ],
      MusicPlatform.qishui => [
        (
          label: '汽水音乐扫码登录',
          leading: Icon(
            Icons.qr_code_scanner_rounded,
            color: primary,
            size: 22,
          ),
          page: const QishuiLoginPage(),
        ),
      ],
    };
    final title = '${platform.label}登录';
    if (!DistributionChannel.isBeta) {
      return _AccountChoiceFrame(
        title: title,
        children: [
          for (final option in options) ...[
            BetaGlassButton(
              onPressed: () => _open(context, option.page),
              child: Text(option.label),
            ),
            const SizedBox(height: 14),
          ],
        ],
      );
    }
    return EntryChoiceFrame(
      routeKey: ValueKey('${platform.name}-glass-login-choice'),
      children: [
        EntryBrandHeading(title: title, subtitle: '选择登录方式'),
        const SizedBox(height: 24),
        EntryGlassPanel(
          child: Column(
            spacing: 8,
            children: [
              for (var i = 0; i < options.length; i++)
                EntryChoiceTile(
                  title: options[i].label,
                  leading: options[i].leading,
                  highlight: i == 0,
                  onTap: () => _open(context, options[i].page),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // Use the existing in-app brand silhouettes, tinted to match entry icons.
  Widget _brandIcon(String name, Color color) => Image.asset(
    'assets/images/kugou-together/invite_$name.png',
    width: 22,
    height: 22,
    fit: BoxFit.contain,
    color: color,
    colorBlendMode: BlendMode.srcIn,
  );
}

/// One explicit switch boundary; errors leave the current account selected.
/// Reading a retained credential never publishes it or starts music playback.
Future<void> openMusicPlatformSwitch(BuildContext context) async {
  GlassInteractionScope.of(context)?.expectMotion();
  // This selection stays above the retained branches while the destination
  // home is prepared. Moving to another branch must not abruptly unmount it.
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push<bool>(
    betaContentRoute<bool>(
      const MusicPlatformSwitchPage(),
      // Repeated same-device trials confirm that this finite selector can
      // restore live glass on its endpoint without a second idle frame.
      finishGlassAtEndpoint: true,
    ),
  );
}

class MusicPlatformSwitchPage extends ConsumerStatefulWidget {
  const MusicPlatformSwitchPage({super.key});
  @override
  ConsumerState<MusicPlatformSwitchPage> createState() =>
      _MusicPlatformSwitchPageState();
}

class _MusicPlatformSwitchPageState
    extends ConsumerState<MusicPlatformSwitchPage> {
  ({PlatformSession? owner, MusicPlatform? active, MusicPlatform target})?
  _selection;
  MusicPlatform? _unreadableTarget;
  String? _error;

  bool get _busy => _selection != null;

  void _beginSelection(MusicPlatform target, {bool clearFeedback = false}) {
    final owner = ref.read(platformAccountProvider).value;
    final active = owner?.platform ?? ref.read(activeGuestPlatformProvider);
    setState(() {
      // Account publication can occur while this page is opaque. Keep its
      // original rows and loading indicator through the reverse animation.
      _selection = (owner: owner, active: active, target: target);
      if (clearFeedback) {
        _error = null;
        _unreadableTarget = null;
      }
    });
  }

  Future<void> _select(MusicPlatform platform) async {
    if (_busy) return;
    // The opt-in capture correlates render and storage phases by time, using
    // fixed event names without including the selected platform or account.
    FrameTimingProbe.markTransition('platform_switch_requested');
    GlassInteractionScope.of(context)?.expectMotion();
    _beginSelection(platform, clearFeedback: true);
    final presentation = ref.read(platformPresentationSwitchProvider.notifier);
    final route = ModalRoute.of(context);
    VoidCallback? release;
    VoidCallback? releaseDecoder;
    var leftSelector = false;
    try {
      // Present the selected row's busy state before audio and storage begin
      // their handoff. The previous owner's checkpoint still precedes publish.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      FrameTimingProbe.markTransition('platform_switch_busy_painted');
      if (ref.read(activeGuestPlatformProvider) != null) {
        await ref.read(guestPlatformProvider.notifier).select(platform);
        if (mounted) {
          GoRouter.of(context).go('/music/recommend');
          if (ModalRoute.isCurrentOf(context) == true) {
            Navigator.of(context).pop(true);
            leftSelector = true;
          }
        }
        return;
      }
      final snapshots = ref.read(platformDisplaySnapshotsProvider);
      final controller = ref.read(platformAccountProvider.notifier);
      snapshots.captureArtwork(
        platformDisplayOwner(ref.read(platformAccountProvider).value),
      );
      FrameTimingProbe.markTransition('platform_switch_outgoing_artwork_ready');
      release = presentation.holdUntilReleased();
      if (DistributionChannel.isBeta) {
        releaseDecoder = controller.holdPreparedDecoderRelease?.call();
      }
      final switched = await controller.switchRetainedPlatform(
        platform,
        isCurrent: () => mounted && route?.isCurrent != false,
      );
      if (!mounted || route?.isCurrent == false) return;
      if (!switched) {
        // Without a retained credential the login flow owns its audio handoff.
        releaseDecoder?.call();
        releaseDecoder = null;
        final success = await Navigator.of(context).push<bool>(
          betaEntryRoute(PlatformLoginOptionsPage(platform: platform)),
        );
        if (success != true) return;
      }
      if (mounted) leftSelector = await _enterHome(release: release);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          if (error is CredentialStoreException || error is TimeoutException) {
            // A broken TARGET credential must not strand a healthy CURRENT
            // account. Only a subsequent, user-requested login may replace it.
            _unreadableTarget = platform;
            _error = error is CredentialStoreException
                ? error.message
                : '该平台登录资料仍在处理中，可重试或重新登录；原资料已保留';
          } else {
            _error = '切换未完成，请重试；原账号数据已保留。';
          }
        });
      }
    } finally {
      // Failure, cancelled login and a route removed during an async read must
      // all release the same gate; it never owns or changes account storage.
      release?.call();
      final resumeRelease = releaseDecoder;
      if (resumeRelease != null) {
        if (leftSelector && route != null) {
          unawaited(
            route.completed.then<void>((_) => Timer.run(resumeRelease)),
          );
        } else {
          resumeRelease();
        }
      }
      if (mounted && !leftSelector) setState(() => _selection = null);
    }
  }

  Future<bool> _enterHome({VoidCallback? release}) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final owner = platformDisplayOwner(
      container.read(platformAccountProvider).value,
    );
    final route = ModalRoute.of(context);
    final snapshots = container.read(platformDisplaySnapshotsProvider);
    final lease = await container.read(platformHomePreparationProvider)(
      container,
    );
    if (!mounted ||
        platformDisplayOwner(container.read(platformAccountProvider).value) !=
            owner) {
      lease.dispose();
      return false;
    }
    snapshots.seedHomeArtwork(owner);
    FrameTimingProbe.markTransition('platform_switch_home_cache_ready');
    container
        .read(platformHomeVisitProvider.notifier)
        .begin(
          lease,
          // The real shell supplies the matching parent translation. Standalone
          // hosts with a Material shell keep the root's local entrance.
          handoff: route is BetaContentRoute && route.hasSharedParentMotion
              ? route.animation
              : null,
        );
    // A single root navigation clears the departed platform's subpage stack.
    // The destination surface owns the live entrance instead of cutting to a
    // rebuilt profile underneath this selection route.
    final router = GoRouter.of(context);
    router.go('/music/recommend');
    // Publish the prepared visit and its root together, then paint once under
    // the still-opaque selector before starting the existing reverse route.
    release?.call();
    await WidgetsBinding.instance.endOfFrame;
    // Keep the real selector visible until the cached destination is laid out.
    // Its normal reversible route exit then reveals the prepared home.
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      FrameTimingProbe.markTransition('platform_switch_selector_exit');
      Navigator.of(context).pop(true);
      return true;
    }
    return false;
  }

  Future<void> _reauthenticate(MusicPlatform platform) async {
    if (_busy) return;
    _beginSelection(platform);
    var leftSelector = false;
    try {
      final success = await Navigator.of(context).push<bool>(
        betaEntryRoute(PlatformLoginOptionsPage(platform: platform)),
      );
      // Cancelling the form leaves the selected account and both stores alone.
      // The existing controller owns authentication, durable save and publish.
      if (mounted && success == true) leftSelector = await _enterHome();
    } finally {
      if (mounted && !leftSelector) setState(() => _selection = null);
    }
  }

  Widget _platformButton(MusicPlatform platform, MusicPlatform? active) {
    final caption =
        '${platform.label}音乐'
        '${platform == active ? ' · 当前平台' : ''}';
    Widget button(double height) => BetaGlassButton(
      height: height,
      loading: _selection?.target == platform,
      onPressed: _busy || platform == active ? null : () => _select(platform),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlatformSwitchMark(platform),
          const SizedBox(width: 10),
          Flexible(child: Text(caption, textAlign: TextAlign.center)),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context);
        if (constraints.maxWidth >= 270 &&
            scale.scale(MusicTypography.subheadlineSize) <=
                MusicTypography.subheadlineSize) {
          return button(52);
        }
        // The current-platform suffix can wrap at large accessibility sizes.
        // Measure the same inherited type style instead of clipping two lines
        // inside the shared button's normal 52dp height or shrinking the text.
        final painter =
            TextPainter(
              text: TextSpan(
                text: caption,
                style: DefaultTextStyle.of(context).style.merge(
                  const TextStyle(
                    fontSize: MusicTypography.subheadlineSize,
                    fontWeight: MusicTypography.bodyWeight,
                  ),
                ),
              ),
              textScaler: scale,
              textDirection: Directionality.of(context),
            )..layout(
              maxWidth: (constraints.maxWidth - 73).clamp(1, double.infinity),
            );
        final height = painter.height + 24;
        painter.dispose();
        return button(height > 52 ? height : 52);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = _selection;
    final owner = selection == null
        ? ref.watch(platformAccountProvider).value
        : selection.owner;
    final active = selection == null
        ? owner?.platform ?? ref.watch(activeGuestPlatformProvider)
        : selection.active;
    final logout = owner == null
        ? null
        : AccountSignOutButton(
            key: ValueKey(owner.ownerId),
            owner: owner,
            enabled: !_busy,
            inPlatformSwitcher: true,
          );
    final colors = Theme.of(context).colorScheme;
    final feedback = <Widget>[
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: Text(
            _error!,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ),
      if (_unreadableTarget != null) ...[
        const SizedBox(height: 16),
        BetaGlassButton(
          key: const ValueKey('platform-switch-reauthenticate'),
          loading: _busy,
          onPressed: _busy ? null : () => _reauthenticate(_unreadableTarget!),
          child: Text('重新登录${_unreadableTarget?.label}'),
        ),
      ],
    ];
    if (!DistributionChannel.isBeta) {
      return _AccountChoiceFrame(
        title: '切换音乐平台',
        children: [
          for (final platform in MusicPlatform.values) ...[
            _platformButton(platform, active),
            const SizedBox(height: 14),
          ],
          ?logout,
          ...feedback,
        ],
      );
    }
    return EntryChoiceFrame(
      routeKey: const ValueKey('glass-platform-switch'),
      children: [
        const EntryBrandHeading(title: '切换音乐平台'),
        const SizedBox(height: 24),
        if (active != null) ...[
          EntryChoiceTile(
            title: '${active.label}音乐',
            leading: PlatformSwitchMark(active),
            trailing: const EntryCurrentStatus('当前平台'),
          ),
          const SizedBox(height: 24),
        ],
        Text('切换到', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        for (final platform in MusicPlatform.values)
          if (platform != active) ...[
            EntryChoiceTile(
              title: '${platform.label}音乐',
              leading: PlatformSwitchMark(platform),
              busy: selection?.target == platform,
              onTap: _busy ? null : () => _select(platform),
            ),
            const SizedBox(height: 10),
          ],
        ?logout,
        if (feedback.isNotEmpty) ...[const SizedBox(height: 16), ...feedback],
      ],
    );
  }
}

class _AccountChoiceFrame extends StatelessWidget {
  const _AccountChoiceFrame({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => BetaControlMaterial.uniform(
    child: BetaEntryTransitionCache(
      child: BetaMusicChromeCover(
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                // These controls are disjoint peers over one page surface. Share
                // their backdrop read, retaining each lens, spring and shadow.
                // Nested save layers/backers automatically opt out in the renderer.
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassBackdropGroup(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
                        child: Row(
                          children: [
                            const BetaGlassBackButton(),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Text(
                                title,
                                style: const TextStyle(
                                  fontSize: MusicTypography.titleSize,
                                  fontWeight: MusicTypography.titleWeight,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: BetaGlassScrollBody(
                        padding: const EdgeInsets.fromLTRB(24, 30, 24, 32),
                        lazy: true,
                        children: children,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
