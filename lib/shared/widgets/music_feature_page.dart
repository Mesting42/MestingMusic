import 'package:flutter/material.dart';
import '../../app/windows/desktop_page_frame.dart';
import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';
import 'apple_settings.dart';
import 'beta_glass_controls.dart';
import 'beta_secondary_music_layout.dart';
import '../../features/themes/music_typography.dart';

/// Secondary music pages inherit the existing neutral surface, readable type
/// and independent glass navigation. Feature state stays with each caller.
class MusicFeaturePage extends StatelessWidget {
  const MusicFeaturePage({
    required this.title,
    required this.child,
    this.actions,
    this.settingsPage = false,
    super.key,
  });
  final String title;
  final Widget child;
  final List<Widget>? actions;
  final bool settingsPage;
  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? DesktopPageFrame(
          title: title,
          actions: actions ?? const [],
          maxWidth: settingsPage ? 1000 : 1280,
          child: child,
        )
      : settingsPage && DistributionChannel.isBeta
      ? AppleSettingsPage(
          title: title,
          actions: actions ?? const [],
          wrapMusicLayout: true,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: SizedBox.expand(child: child),
            ),
          ),
        )
      : BetaSecondaryMusicLayout.wrap(
          context,
          Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            appBar: AppBar(
              leadingWidth: 68,
              leading: const Center(child: BetaGlassBackButton()),
              title: Text(title, style: MusicTypography.headline),
              actions: actions,
            ),
            body: SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: SizedBox.expand(child: child),
                ),
              ),
            ),
          ),
        );
}

class MusicFeatureMessage extends StatelessWidget {
  const MusicFeatureMessage({required this.message, this.onRetry, super.key});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: MusicTypography.calloutSize,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 20),
            BetaGlassButton(
              onPressed: onRetry,
              accent: true,
              child: const Text('重试'),
            ),
          ],
        ],
      ),
    ),
  );
}
