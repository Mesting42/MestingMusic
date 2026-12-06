import 'package:flutter/material.dart';

import '../../../app/windows/desktop_window_chrome.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../auth/presentation/entry_glass.dart';
import '../domain/platform_session.dart';
import 'platform_app_icon.dart';

/// The chooser only presents the active platform and available destinations.
/// Account restoration and any required sign-in stay in the route controller.
class DesktopPlatformSwitch extends StatelessWidget {
  const DesktopPlatformSwitch({
    required this.active,
    required this.target,
    required this.busy,
    required this.feedback,
    required this.onSelect,
    this.logout,
    super.key,
  });

  final MusicPlatform? active;
  final MusicPlatform? target;
  final bool busy;
  final List<Widget> feedback;
  final ValueChanged<MusicPlatform> onSelect;
  final Widget? logout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = active;
    final statusColor = theme.brightness == Brightness.dark
        ? const Color(0xffffb275)
        : const Color(0xff8f3b00);
    return BetaEntryTransitionCache(
      child: BetaMusicChromeCover(
        child: Scaffold(
          key: const ValueKey('glass-platform-switch'),
          body: EntryGlassBackdrop(
            child: DesktopTitleBarInset(
              child: Align(
                alignment: const Alignment(0, -.10),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 30),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 780),
                    child: LayoutBuilder(
                      builder: (context, bounds) {
                        final destinations = [
                          for (final platform in MusicPlatform.values)
                            if (platform != current)
                              EntryChoiceTile(
                                key: ValueKey(
                                  'platform-switch-${platform.name}',
                                ),
                                title: '${platform.label}音乐',
                                leading: PlatformSwitchMark(platform, size: 40),
                                minimumHeight: 116,
                                titleSize: 22,
                                horizontalPadding: 22,
                                busy: busy && target == platform,
                                onTap: busy ? null : () => onSelect(platform),
                              ),
                        ];
                        final wide =
                            bounds.maxWidth >= (current == null ? 760 : 565) &&
                            MediaQuery.textScalerOf(context).scale(16) <= 23;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                const BetaGlassBackButton(compact: true),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Semantics(
                                    header: true,
                                    child: Text(
                                      '切换音乐平台',
                                      style: theme.textTheme.headlineMedium,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 34),
                            if (current != null) ...[
                              EntryChoiceTile(
                                key: const ValueKey('platform-switch-current'),
                                title: '${current.label}音乐',
                                leading: PlatformSwitchMark(current, size: 34),
                                minimumHeight: 72,
                                titleSize: 22,
                                horizontalPadding: 22,
                                trailing: Text(
                                  '当前平台',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: statusColor,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 40),
                            ],
                            Text('切换到', style: theme.textTheme.titleMedium),
                            const SizedBox(height: 14),
                            if (wide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 20,
                                children: [
                                  for (final tile in destinations)
                                    Expanded(child: tile),
                                ],
                              )
                            else
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 10,
                                children: destinations,
                              ),
                            if (logout != null) ...[
                              const SizedBox(height: 12),
                              logout!,
                            ],
                            if (feedback.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              ...feedback,
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
