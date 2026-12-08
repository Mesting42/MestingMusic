import 'package:flutter/cupertino.dart';
import '../../themes/theme_pack/theme_pack.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../themes/beta_appearance.dart';
import '../../themes/glass_rendering_mode.dart';
import '../../themes/music_theme_tokens.dart';
import '../../../shared/widgets/beta_glass_rendering.dart';
import '../../../shared/layout/adaptive_layout.dart';

/// Composition and optical values from liquid_glass_widgets' official
/// example/lib/apple_music/apple_music_demo.dart (MIT). Keep these centralized:
/// the package owns the spring, press/drag physics and accessory morphing.
LiquidGlassSettings betaMusicPillGlass(
  BuildContext context, {
  bool opaquePerformance = false,
}) => BetaGlassRendering.tune(
  context,
  LiquidGlassSettings(
    glassColor: hasBikiniTheme(context)
        ? Theme.of(
            context,
          ).colorScheme.surfaceContainerLow.withValues(alpha: .96)
        : context.musicThemeTokens.appearanceColor(
            const Color(0x80F2F2F7),
            const Color(0xCC1C1C1E),
          ),
    thickness: 30,
    blur: 2,
    lightIntensity: Theme.of(context).brightness == Brightness.dark ? .18 : .28,
    chromaticAberration: .01,
    saturation: 1.2,
    fresnelStrength: Theme.of(context).brightness == Brightness.dark ? 0 : .2,
  ),
  minimumOpacity: opaquePerformance ? 1 : .90,
);

const betaMusicRoutes = [
  '/music/recommend',
  '/music',
  '/music/library',
  '/profile',
];
const betaMusicTabs = [
  GlassTab(
    label: '发现',
    icon: Icon(CupertinoIcons.compass),
    activeIcon: Icon(CupertinoIcons.compass_fill),
  ),
  GlassTab(
    label: '功能',
    icon: Icon(CupertinoIcons.square_grid_2x2),
    activeIcon: Icon(CupertinoIcons.square_grid_2x2_fill),
  ),
  GlassTab(
    label: '音乐库',
    icon: Icon(CupertinoIcons.music_albums),
    activeIcon: Icon(CupertinoIcons.music_albums_fill),
  ),
  GlassTab(
    label: '我的',
    icon: Icon(CupertinoIcons.person),
    activeIcon: Icon(CupertinoIcons.person_fill),
  ),
];

const qishuiMusicTabs = [
  GlassTab(
    label: '发现',
    icon: Icon(CupertinoIcons.compass),
    activeIcon: Icon(CupertinoIcons.compass_fill),
  ),
  GlassTab(
    label: '音乐',
    icon: Icon(CupertinoIcons.music_note_2),
    activeIcon: Icon(CupertinoIcons.music_note_2),
  ),
  GlassTab(
    label: '我的',
    icon: Icon(CupertinoIcons.person),
    activeIcon: Icon(CupertinoIcons.person_fill),
  ),
];

/// Visual destinations are distinct from the four stable retained branches.
/// This mapping is shared with tests so Mine can never select library by index.
int qishuiVisualTab(int branch) => branch >= 2 ? 2 : branch;
int qishuiBranchTab(int visual) => visual == 2 ? 3 : visual;

class BetaMusicBottomBar extends StatelessWidget {
  const BetaMusicBottomBar({
    required this.selectedIndex,
    required this.onTabSelected,
    required this.searchConfig,
    this.isSearchActive = false,
    this.inline = false,
    this.accessory,
    this.accessoryEnabled = true,
    this.soda = false,
    this.onTouchStart,
    super.key,
  });
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final GlassSearchBarConfig searchConfig;
  final bool isSearchActive, inline, accessoryEnabled;
  final bool soda;
  final VoidCallback? onTouchStart;
  final Widget? accessory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bikini = hasBikiniTheme(context);
    final clearTabs = !bikini && !soda && !isSearchActive;
    // In Performance mode the tabs and search use an opaque surface.
    final clearMaterial =
        clearTabs && !BetaGlassRendering.performanceOf(context);
    final surfaceTint = bikini
        ? theme.colorScheme.surfaceContainerLow.withValues(alpha: .96)
        : context.musicThemeTokens.appearanceColor(
            const Color(0x80F2F2F7),
            const Color(0xAA1C1C1E),
          );
    // The search pill inherits this color. Its lens uses zero alpha at rest.
    // The motion material raises alpha and uses the theme's RGB as fill.
    final clearTint =
        GlassRenderingModeScope.of(context) == GlassRenderingMode.adaptive
        ? surfaceTint.withValues(alpha: 0)
        : Colors.transparent;
    final foreground = theme.colorScheme.onSurface;
    final scaled = (MediaQuery.textScalerOf(context).scale(24) - 24).clamp(
      0.0,
      28.0,
    );
    final tabBar = GlassTabBar.searchable(
      key: const ValueKey('beta6-official-music-bar'),
      tabs: soda ? qishuiMusicTabs : betaMusicTabs,
      selectedIndex: soda ? qishuiVisualTab(selectedIndex) : selectedIndex,
      onTabSelected: soda
          ? (index) => onTabSelected(qishuiBranchTab(index))
          : onTabSelected,
      isSearchActive: isSearchActive,
      // At narrow widths the two transport buttons already consume most of
      // an inline accessory. Keep the shared glass capsule expanded so large
      // text never squeezes its controls out of the available row.
      bottomAccessoryPlacement:
          inline &&
              MediaQuery.sizeOf(context).width >= 360 &&
              MediaQuery.textScalerOf(context).scale(12) <= 18
          ? GlassTabBarAccessoryPlacement.inline
          : GlassTabBarAccessoryPlacement.expanded,
      bottomAccessory: accessory,
      bottomAccessoryEnabled: accessoryEnabled,
      bottomAccessoryHeight: 50 + scaled,
      barHeight: 64 + scaled,
      searchBarHeight: 50 + scaled,
      horizontalPadding: 20,
      verticalPadding: 16,
      spacing: 8,
      // Give the moving lens room at either end without scaling the entire
      // bar toward the viewport edges. The tab spring and drag stay active.
      indicatorExpansion: clearTabs
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 8)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      pressScale: clearTabs ? 1.0 : null,
      selectedIconColor: bikini
          ? theme.colorScheme.onPrimaryContainer
          : BetaAppearance.navigation(Theme.of(context).brightness),
      selectedLabelColor: bikini
          ? theme.colorScheme.onPrimaryContainer
          : BetaAppearance.navigationLabel(Theme.of(context).brightness),
      unselectedIconColor: foreground.withValues(alpha: .9),
      unselectedLabelColor: foreground.withValues(alpha: .9),
      // Keep the selected lens neutral and translucent; a heavy inverse tint
      // behind the caption erases red-on-glass contrast in both appearances.
      indicatorColor: bikini
          ? theme.colorScheme.primaryContainer
          : context.musicThemeTokens.appearanceColor(
              const Color(0x33FFFFFF),
              const Color(0x0DFFFFFF),
            ),
      performanceSelectionColor: bikini
          ? Color.alphaBlend(
              theme.colorScheme.primaryContainer.withValues(alpha: .66),
              theme.colorScheme.surfaceContainerLow,
            )
          : null,
      labelFontSize: 10,
      iconSize: 28,
      iconLabelSpacing: 0,
      quality: BetaGlassRendering.chromeOf(context),
      interactionBehavior: GlassInteractionBehavior.full,
      // Scroll-bottom whitening can flatten a compact pill's optical body.
      // Readability comes from the shared material, not a scroll-time white veil.
      whitenAtBottom: false,
      settings: BetaGlassRendering.tune(
        context,
        LiquidGlassSettings(
          glassColor: clearMaterial ? clearTint : surfaceTint,
          shadowElevation: clearMaterial ? 0 : 1,
          thickness: 30,
          blur: 2,
          chromaticAberration: .01,
          lightAngle: GlassDefaults.lightAngle,
          lightIntensity: Theme.of(context).brightness == Brightness.dark
              ? .2
              : .28,
          ambientStrength: 0,
          refractiveIndex: 1.2,
          fresnelStrength: Theme.of(context).brightness == Brightness.dark
              ? 0
              : .2,
          saturation: 1.2,
          specularSharpness: GlassSpecularSharpness.medium,
        ),
        minimumOpacity: 1,
      ),
      searchConfig: searchConfig,
    );
    // The native tab lens lifts on pointer down, before selection is issued.
    // Adaptive glass can enter its motion material on that same frame.
    final bar = onTouchStart == null
        ? tabBar
        : Listener(onPointerDown: (_) => onTouchStart!(), child: tabBar);
    if (!mestingIsTabletWindow(MediaQuery.sizeOf(context))) return bar;
    // A generous tablet ceiling keeps all destinations, search and the mini
    // player together without stretching their gaps across a landscape screen.
    // Local layout constraints still win in split windows; phone geometry is
    // unchanged. The library sees the real bounded width for drag/hit testing.
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        key: const ValueKey('mesting-tablet-navigation-frame'),
        constraints: const BoxConstraints(maxWidth: 720),
        child: bar,
      ),
    );
  }
}

/// Three-button and four-button themes use the same retained branch IDs as
/// the portrait bar. The search action opens the shell's existing search.
class TabletMusicNavigation extends StatelessWidget {
  const TabletMusicNavigation({
    required this.selected,
    required this.soda,
    required this.onSelected,
    required this.onSearch,
    super.key,
  });

  final int selected;
  final bool soda;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tabs = soda ? qishuiMusicTabs : betaMusicTabs;
    final current = soda ? qishuiVisualTab(selected) : selected;
    return SafeArea(
      right: false,
      child: SizedBox(
        key: const ValueKey('mesting-landscape-tablet-navigation'),
        width: MediaQuery.sizeOf(context).width >= 1000 ? 150 : 122,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 0, 12),
          child: Material(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(CupertinoIcons.search, size: 19),
                  title: const Text('搜索'),
                  onTap: onSearch,
                ),
                for (final (i, tab) in tabs.indexed)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    minLeadingWidth: 19,
                    horizontalTitleGap: 8,
                    selected: i == current,
                    selectedColor: colors.onPrimaryContainer,
                    selectedTileColor: colors.primaryContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    leading: i == current
                        ? tab.activeIcon ?? tab.icon
                        : tab.icon,
                    title: Text(
                      tab.label ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => onSelected(soda ? qishuiBranchTab(i) : i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
