import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../features/themes/beta_appearance.dart';
import '../../features/themes/desktop_music_typography.dart';
import '../../features/themes/music_typography.dart';
import '../../shared/widgets/artwork_image.dart';
import 'desktop_glass.dart';

/// Shares one scroll position across profile columns and stacks them in a
/// snapped window. The content slivers keep each platform's paging and state.
class DesktopProfileColumns extends StatelessWidget {
  const DesktopProfileColumns({
    required this.identity,
    required this.content,
    super.key,
  });

  final Widget identity;
  final List<Widget> content;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.crossAxisExtent >= 780;
      final left = SliverPadding(
        padding: EdgeInsets.only(right: wide ? 22 : 0, bottom: 20),
        sliver: SliverToBoxAdapter(child: identity),
      );
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: wide ? 28 : 16),
        sliver: wide
            ? SliverCrossAxisGroup(
                slivers: [
                  SliverConstrainedCrossAxis(
                    maxExtent: (constraints.crossAxisExtent * .26).clamp(
                      242.0,
                      340.0,
                    ),
                    sliver: left,
                  ),
                  SliverCrossAxisExpanded(
                    flex: 1,
                    sliver: SliverMainAxisGroup(slivers: content),
                  ),
                ],
              )
            : SliverMainAxisGroup(slivers: [left, ...content]),
      );
    },
  );
}

class DesktopProfileHeading extends StatelessWidget {
  const DesktopProfileHeading({required this.actions, this.status, super.key});
  final List<Widget> actions;
  final Widget? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              '我的',
              style: DesktopMusicTypography.pageTitle.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
        ...actions,
      ],
    );
    final centeredStatus = status;
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 17, 24, 21),
      child: centeredStatus == null
          ? heading
          : LayoutBuilder(
              builder: (context, bounds) {
                // Reserve equal space on both sides so action widths cannot
                // shift the status away from the profile's true center.
                final inline = bounds.maxWidth >= 565;
                return Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.only(bottom: inline ? 0 : 48),
                      child: heading,
                    ),
                    Positioned.fill(
                      child: Align(
                        alignment: inline
                            ? Alignment.center
                            : Alignment.bottomCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: inline ? bounds.maxWidth - 350 : 270,
                          ),
                          child: centeredStatus,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class DesktopProfileIdentity extends StatelessWidget {
  const DesktopProfileIdentity({
    required this.artwork,
    required this.child,
    super.key,
  }) : portraitSpotlight = false;

  const DesktopProfileIdentity.spotlight({required this.child, super.key})
    : artwork = '',
      portraitSpotlight = true;

  final String artwork;
  final Widget child;
  final bool portraitSpotlight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final radius = BorderRadius.circular(20);
    if (portraitSpotlight) {
      // Ground the portrait with a small halo so account metrics have a quiet
      // background even when the source avatar contains saturated colors.
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [
                    Color(0xff1a2230),
                    Color(0xff141922),
                    Color(0xff10151d),
                  ]
                : const [
                    Color(0xffeef4fc),
                    Color(0xfff5f7fa),
                    Color(0xffebeff5),
                  ],
          ),
          border: Border.all(
            color: dark ? const Color(0xff364152) : const Color(0xffd9e0eb),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 17),
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: RadialGradient(
              center: const Alignment(-.85, -.12),
              radius: .62,
              colors: [
                (dark ? const Color(0xff5b89cf) : Colors.white).withValues(
                  alpha: dark ? .16 : .24,
                ),
                Colors.transparent,
              ],
            ),
          ),
          child: child,
        ),
      );
    }
    final tint = Color.alphaBlend(
      colors.primary.withValues(alpha: dark ? .17 : .10),
      colors.surfaceContainerHigh,
    );
    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: tint,
              child: artwork.isEmpty
                  ? null
                  : ExcludeSemantics(
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 20,
                          sigmaY: 20,
                        ),
                        child: ArtworkImage(uri: artwork, fit: BoxFit.cover),
                      ),
                    ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    tint.withValues(alpha: dark ? .65 : .78),
                    tint.withValues(alpha: .94),
                  ],
                ),
                border: Border.all(color: colors.outlineVariant),
                borderRadius: radius,
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.all(17), child: child),
        ],
      ),
    );
  }
}

class DesktopProfileAction extends StatelessWidget {
  const DesktopProfileAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => DesktopGlass(
    radius: 18,
    child: TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        minimumSize: const Size(34, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
  );
}

/// Both catalog and built-in services share one row geometry and accent.
class DesktopProfileServiceRow extends StatelessWidget {
  const DesktopProfileServiceRow({
    required this.title,
    required this.icon,
    required this.onTap,
    this.trailing,
    super.key,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 18),
    horizontalTitleGap: 14,
    minLeadingWidth: 22,
    minTileHeight: 44,
    minVerticalPadding: 6,
    visualDensity: VisualDensity.standard,
    titleAlignment: ListTileTitleAlignment.center,
    enabled: onTap != null,
    leading: SizedBox(
      width: 22,
      child: Icon(
        icon,
        size: 20,
        color: BetaAppearance.accent(Theme.of(context).brightness),
      ),
    ),
    title: Text(
      title,
      style: const TextStyle(
        fontSize: MusicTypography.bodySize,
        fontWeight: MusicTypography.titleWeight,
      ),
    ),
    trailing: trailing ?? const Icon(CupertinoIcons.chevron_right, size: 16),
    onTap: onTap,
  );
}
