// Pinned Easy exposes its blender exclusion as an internal integration API.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_blender.dart'
    show LiquidGlassBlenderScope;
import '../../widgets/surfaces/glass_tab_bar.dart' show GlassTab;
import '../engine/liquid_glass_settings.dart';
import '../engine/liquid_shape.dart';
import 'easy_glass_bridge.dart';

/// Adapts navigation data, never navigation ownership. Easy's dual-layer bar
/// paints the glyph row before its lifted lens, so the lens sees the tabs and
/// not a backdrop copied before those glyphs existed.
class EasyTabBar extends StatelessWidget {
  const EasyTabBar(
      {required this.tabs,
      required this.index,
      required this.onChanged,
      required this.height,
      required this.settings,
      required this.selectedColor,
      required this.unselectedColor,
      this.iconSize = 28,
      this.labelSize = 10,
      super.key});
  final List<GlassTab> tabs;
  final int index;
  final ValueChanged<int> onChanged;
  final double height, iconSize, labelSize;
  final LiquidGlassSettings settings;
  final Color selectedColor, unselectedColor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 1 || box.maxHeight < 1) {
          return const SizedBox.shrink();
        }
        // The retained search shell releases its compact width before its boolean
        // state flips. A four-cell native bar cannot lay out in that narrow slot.
        // Keep the selected glyph until the spring has restored enough space.
        if (box.maxWidth < tabs.length * (iconSize + labelSize * 2)) {
          return EasyGlassSurface(
              shape: const LiquidRoundedRectangle(borderRadius: 32),
              settings: settings,
              independent: true,
              child: Center(
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: IconTheme(
                          data: IconThemeData(
                              color: selectedColor, size: iconSize),
                          child: tabs[index].activeIcon ??
                              tabs[index].icon ??
                              const SizedBox.shrink()))));
        }
        return GlassMotionMaterial(
          builder: (context, quality, _) => _buildBar(context, box, quality),
        );
      });

  Widget _buildBar(BuildContext context, BoxConstraints box, double quality) {
    EasyGlassMaterial.configureEngine(context);
    final performance = GlassRendererScope.performanceOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final lite =
        performance || quality == 0 || MediaQuery.highContrastOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bar = easy.LiquidGlassTabBar(
      width: box.maxWidth,
      height: height,
      margin: EdgeInsets.zero,
      alignment: Alignment.bottomCenter,
      selectedIndex: index,
      onChanged: onChanged,
      items: [
        for (final tab in tabs)
          easy.LiquidGlassTabBarItem(
            label: tab.label,
            iconBuilder: (_, glyph) => IconTheme(
              data: IconThemeData(color: glyph.color, size: glyph.size),
              child: glyph.selected
                  ? tab.activeIcon ?? tab.icon ?? const SizedBox.shrink()
                  : tab.icon ?? const SizedBox.shrink(),
            ),
          )
      ],
      itemStyle: easy.LiquidGlassTabItemStyle(
        selectedColor: selectedColor,
        unselectedColor: unselectedColor,
        iconSize: iconSize,
        underGlassIconSize: iconSize + 2,
        labelFontSize: labelSize,
        underGlassLabelFontSize: labelSize,
        iconLabelGap: 0,
      ),
      style: EasyGlassMaterial.style(settings, quality: quality, shadow: !lite)
          .copyWith(
        liteGlass: lite,
        blur: lite ? 0 : 2 * quality,
        color: GlassMotionMaterial.tint(
          dark ? const Color(0xC41C1C1E) : const Color(0xB3F7F7FA),
          quality,
        ),
      ),
      swell:
          performance || reduced ? null : const easy.LiquidGlassTabBarSwell(),
      pillStyle: easy.LiquidGlassTabPillStyle(
        mode: reduced
            ? easy.LiquidGlassPillMode.none
            : easy.LiquidGlassPillMode.both,
        animated: !reduced,
        // The Lite pill is translucent and above the glyph row, never an
        // opaque gray patch. Its magnifier must also avoid a backdrop read.
        glassStyle: const easy.LiquidGlassStyle()
            .copyWith(liteGlass: lite, blur: 0, color: const Color(0x18FFFFFF)),
        magnifierPill: easy.LiquidGlassTabMagnifierPillStyle(
            enabled: !lite && quality >= .85),
        behavior: performance
            ? const easy.LiquidGlassTabPillBehavior(
                travelDuration: .18,
                travelBounce: 0,
                liftDuration: .12,
                liftBounce: 0,
                dragDuration: .12,
                dragBounce: 0,
                glassFadeDuration: .14,
                landingWobbleStrength: 0,
              )
            : const easy.LiquidGlassTabPillBehavior(),
      ),
    );
    final content = reduced
        ? bar
        : bar.buildGlassPillBar(
            body: const SizedBox.expand(), bottomInset: 0, pixelRatio: .7,
            useImpellerBackdrop: ui.ImageFilter.isShaderFilterSupported,
            capsuleShaderBlur: true,
            singleRowDuringLite: quality == 0,
            // Native Impeller reads the live scene. Lite reads nothing. Do not
            // start a per-frame full-page capture to emulate the Android effect.
            realTimeCapture: false,
          );
    return easy.LiquidGlassBatch.exclude(
      child: LiquidGlassBlenderScope.exclude(
        child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: content),
      ),
    );
  }
}
