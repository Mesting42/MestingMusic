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
import '../../../core/security/credential_failure.dart';
import '../../auth/presentation/beta_welcome_page.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_display_snapshots.dart';
import 'platform_home_visit.dart';
import '../netease/netease_login.dart';
import 'platform_account_page.dart';
import '../../themes/music_typography.dart';

/// Platform selection owns navigation only. Forms, glass controls and page
/// movement are the same components used by the existing Kugou login.
class PlatformLoginOptionsPage extends StatelessWidget {
  const PlatformLoginOptionsPage({
    required this.platform,
    this.retainCurrentPlatform = false,
    super.key,
  });
  final bool retainCurrentPlatform;
  final MusicPlatform platform;

  Future<void> _open(BuildContext context, Widget page) async {
    final result = await Navigator.of(context).push<bool>(betaEntryRoute(page));
    if (result == true && context.mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => _AccountChoiceFrame(
    title: '${platform.label}登录',
    children: [
      if (platform == MusicPlatform.qishui)
        BetaGlassButton(
          onPressed: () => _open(context, const QishuiLoginPage()),
          child: const Text('汽水音乐扫码登录'),
        )
      else if (platform == MusicPlatform.kugou)
        for (final item in const [
          (PlatformLoginMethod.phone, '手机号登录'),
          (PlatformLoginMethod.kugouQr, '酷狗扫码登录'),
          (PlatformLoginMethod.wechatQr, '微信扫码登录'),
          (PlatformLoginMethod.qqQr, 'QQ 扫码登录'),
        ]) ...[
          BetaGlassButton(
            onPressed: () => _open(
              context,
              PlatformAccountPage(
                initialMethod: item.$1,
                loginOnly: true,
                retainCurrentPlatform: retainCurrentPlatform,
              ),
            ),
            child: Text(item.$2),
          ),
          const SizedBox(height: 14),
        ]
      else
        for (final method in NeteaseLoginMethod.values) ...[
          BetaGlassButton(
            onPressed: () => _open(
              context,
              PlatformAccountPage(
                platform: platform,
                neteaseMethod: method,
                loginOnly: true,
                retainCurrentPlatform: retainCurrentPlatform,
              ),
            ),
            child: Text(method.label),
          ),
          const SizedBox(height: 14),
        ],
    ],
  );
}

/// One explicit switch boundary; errors leave the current account selected.
/// Reading a retained credential never publishes it or starts music playback.
Future<void> openMusicPlatformSwitch(BuildContext context) async {
  // This selection stays above the retained branches while the destination
  // home is prepared. Moving to another branch must not abruptly unmount it.
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push<bool>(betaEntryRoute<bool>(const MusicPlatformSwitchPage()));
}

class MusicPlatformSwitchPage extends ConsumerStatefulWidget {
  const MusicPlatformSwitchPage({super.key});
  @override
  ConsumerState<MusicPlatformSwitchPage> createState() =>
      _MusicPlatformSwitchPageState();
}

class _MusicPlatformSwitchPageState
    extends ConsumerState<MusicPlatformSwitchPage> {
  bool _busy = false;
  MusicPlatform? _target;
  MusicPlatform? _unreadableTarget;
  String? _error;

  Future<void> _select(MusicPlatform platform) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _target = platform;
      _error = null;
      _unreadableTarget = null;
    });
    final presentation = ref.read(platformPresentationSwitchProvider.notifier);
    VoidCallback? release;
    try {
      final snapshots = ref.read(platformDisplaySnapshotsProvider);
      final controller = ref.read(platformAccountProvider.notifier);
      final saved = await controller.retainedIdentity(platform);
      if (!mounted) return;
      snapshots.captureArtwork(
        platformDisplayOwner(ref.read(platformAccountProvider).value),
      );
      release = presentation.holdUntilReleased();
      if (saved == null) {
        final success = await Navigator.of(context).push<bool>(
          betaEntryRoute(PlatformLoginOptionsPage(platform: platform)),
        );
        if (success != true) return;
      } else {
        await controller.switchPlatform(platform);
      }
      if (mounted) await _enterHome(release: release);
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
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enterHome({VoidCallback? release}) async {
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
      return;
    }
    snapshots.seedHomeArtwork(owner);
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
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _reauthenticate(MusicPlatform platform) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _target = platform;
    });
    try {
      final success = await Navigator.of(context).push<bool>(
        betaEntryRoute(PlatformLoginOptionsPage(platform: platform)),
      );
      // Cancelling the form leaves the selected account and both stores alone.
      // The existing controller owns authentication, durable save and publish.
      if (mounted && success == true) await _enterHome();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _platformButton(MusicPlatform platform, MusicPlatform? active) {
    final caption =
        '${platform.label}音乐'
        '${platform == active ? ' · 当前平台' : ''}';
    Widget button(double height) => BetaGlassButton(
      height: height,
      loading: _busy && _target == platform,
      onPressed: _busy || platform == active ? null : () => _select(platform),
      child: Text(caption, textAlign: TextAlign.center),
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
              maxWidth: (constraints.maxWidth - 36).clamp(1, double.infinity),
            );
        final height = painter.height + 24;
        painter.dispose();
        return button(height > 52 ? height : 52);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(platformAccountProvider).value?.platform;
    return _AccountChoiceFrame(
      title: '切换音乐平台',
      children: [
        for (final platform in MusicPlatform.values) ...[
          _platformButton(platform, active),
          const SizedBox(height: 14),
        ],
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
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
