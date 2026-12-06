import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../app/windows/desktop_page_frame.dart';
import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';
import '../../features/themes/music_typography.dart';
import '../../features/themes/theme_pack/theme_pack.dart';
import 'beta_control_scope.dart';
import 'beta_edge_back.dart';
import 'beta_glass_controls.dart';
import 'beta_music_chrome_scope.dart';
import 'beta_secondary_music_layout.dart';

/// One vocabulary for application settings, including settings opened while
/// using Qishui. This scope changes presentation only, never platform/account
/// ownership or any music page outside the settings route.
class AppleSettingsScope extends StatelessWidget {
  const AppleSettingsScope({
    required this.child,
    this.paintBackdrop = true,
    super.key,
  });
  final Widget child;

  /// Embedded settings share their profile's continuous page backdrop.
  final bool paintBackdrop;

  static const lightProfileCard = Color(0xfff5f5f7);

  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppleSettingsMarker>() !=
      null;
  @override
  Widget build(BuildContext context) {
    if (!DistributionChannel.isBeta) return child;
    final theme = Theme.of(context);
    // Grouped settings use the platform's neutral backing. A selected theme
    // pack keeps its own page/card palette and remains a presentation choice.
    final original = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final themed = hasBikiniTheme(context);
    final scheme = !paintBackdrop
        ? original.copyWith(
            surfaceContainerLow: dark || themed
                ? Color.alphaBlend(
                    original.onSurface.withValues(alpha: .075),
                    original.surface,
                  )
                : lightProfileCard,
          )
        : themed
        ? original
        : theme.colorScheme.copyWith(
            surface: theme.brightness == Brightness.dark
                ? Colors.black
                : const Color(0xfff2f2f7),
            surfaceContainerLow: theme.brightness == Brightness.dark
                ? const Color(0xff1c1c1e)
                : Colors.white,
          );
    return BetaControlScope(
      apple: true,
      child: Theme(
        data: theme.copyWith(
          colorScheme: scheme,
          scaffoldBackgroundColor: scheme.surface,
          appBarTheme: theme.appBarTheme.copyWith(
            centerTitle: true,
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: scheme.surface,
            foregroundColor: scheme.onSurface,
            titleTextStyle: theme.textTheme.titleMedium?.copyWith(
              color: scheme.onSurface,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          actionIconTheme: ActionIconThemeData(
            backButtonIconBuilder: (_) =>
                const Icon(CupertinoIcons.chevron_left),
          ),
          listTileTheme: theme.listTileTheme.copyWith(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            minTileHeight: 52,
            iconColor: scheme.onSurfaceVariant,
            textColor: scheme.onSurface,
            shape: const RoundedRectangleBorder(),
          ),
          inputDecorationTheme: theme.inputDecorationTheme.copyWith(
            filled: true,
            fillColor: scheme.surfaceContainerLow,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        child: _AppleSettingsMarker(
          child: paintBackdrop
              ? ColoredBox(color: scheme.surface, child: child)
              : child,
        ),
      ),
    );
  }
}

class _AppleSettingsMarker extends InheritedWidget {
  const _AppleSettingsMarker({required super.child});
  @override
  bool updateShouldNotify(_AppleSettingsMarker oldWidget) => false;
}

/// Settings use the same 48 dp glass Back affordance and a centered title on
/// every depth. Keep Android/system Back and the existing music chrome lease.
class AppleSettingsPage extends StatelessWidget {
  const AppleSettingsPage({
    required this.title,
    required this.child,
    this.actions = const [],
    this.subtitle = '',
    this.musicChrome = true,
    this.wrapMusicLayout = false,
    this.pageKey,
    super.key,
  });
  final String title, subtitle;
  final Widget child;
  final List<Widget> actions;
  final bool musicChrome;

  /// Secondary music routes can supply missing chrome. Standalone settings
  /// keep the caller's navigation ownership, including laboratory routes.
  final bool wrapMusicLayout;
  final Key? pageKey;
  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? AppleSettingsScope(
          paintBackdrop: false,
          child: DesktopPageFrame(
            title: title,
            subtitle: subtitle,
            actions: actions,
            pageKey: pageKey,
            maxWidth: 1080,
            child: child,
          ),
        )
      : !DistributionChannel.isBeta
      ? Scaffold(
          appBar: AppBar(title: Text(title), actions: actions),
          body: child,
        )
      : BetaSecondaryMusicLayout.wrap(
          context,
          AppleSettingsScope(
            child: Builder(
              builder: (context) => BetaMusicChromeCover(
                enabled: !musicChrome,
                child: BetaEdgeBack(
                  child: Scaffold(
                    key: pageKey,
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    // The Back lens and the disjoint form controls see the
                    // same page backing. Sharing that read avoids another
                    // full-scene backdrop copy while this page is sliding.
                    body: GlassBackdropGroup(
                      requireDisjointBounds: true,
                      child: SafeArea(
                        child: Column(
                          children: [
                            AppleSettingsNavigation(
                              title: title,
                              actions: actions,
                            ),
                            if (subtitle.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  0,
                                  20,
                                  12,
                                ),
                                child: Text(
                                  subtitle,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            Expanded(child: child),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          enabled: wrapMusicLayout,
        );
}

/// Shared header also fits pages with their own scroll/route ownership.
class AppleSettingsNavigation extends StatelessWidget {
  const AppleSettingsNavigation({
    required this.title,
    this.actions = const [],
    this.onBack,
    this.backKey,
    super.key,
  });
  final String title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final Key? backKey;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
    child: SizedBox(
      height: (MediaQuery.textScalerOf(context).scale(17) * 2 + 8).clamp(
        56.0,
        100.0,
      ),
      child: NavigationToolbar(
        centerMiddle: true,
        middleSpacing: 12,
        leading: BetaGlassBackButton(
          key: backKey,
          onPressed: onBack ?? () => Navigator.of(context).maybePop(),
        ),
        middle: Semantics(
          header: true,
          namesRoute: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        trailing: actions.isEmpty
            ? const SizedBox(width: 48)
            : Row(mainAxisSize: MainAxisSize.min, children: actions),
      ),
    ),
  );
}

/// An inset group has one backing and one clip. Individual rows do not add
/// shadows, borders or another optical panel while the group is scrolling.
class AppleSettingsGroup extends StatelessWidget {
  const AppleSettingsGroup({
    required this.child,
    this.padding = EdgeInsets.zero,
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class AppleSettingsIcon extends StatelessWidget {
  const AppleSettingsIcon(this.icon, {required this.color, super.key});
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(7),
    ),
    alignment: Alignment.center,
    child: Icon(icon, color: Colors.white, size: 19),
  );
}

/// A setting row owns tap/keyboard/disabled semantics, while callbacks and
/// persistence remain in the feature. Large text grows vertically.
class AppleSettingsRow extends StatelessWidget {
  const AppleSettingsRow({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    super.key,
  });
  final Widget title;
  final Widget? subtitle, leading, trailing;
  final VoidCallback? onTap;
  final bool selected, enabled;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  DefaultTextStyle.merge(
                    style: (theme.textTheme.bodyLarge ?? const TextStyle())
                        .copyWith(
                          fontSize: MusicTypography.bodySize,
                          color: enabled
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                        ),
                    child: title,
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    DefaultTextStyle.merge(
                      style: (theme.textTheme.bodySmall ?? const TextStyle())
                          .copyWith(
                            fontSize: MusicTypography.footnoteSize,
                            color: scheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                      child: subtitle!,
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 10),
              trailing!,
            ] else if (onTap != null) ...[
              const SizedBox(width: 10),
              Icon(
                CupertinoIcons.chevron_right,
                color: scheme.onSurfaceVariant,
                size: 14,
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      selected: selected,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(48, 48),
        onPressed: enabled ? onTap : null,
        child: content,
      ),
    );
  }
}
