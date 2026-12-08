// Pinned upstream demo component; all integration is kept in this adapter.
// ignore_for_file: implementation_imports
import 'package:liquid_glass_easy/src/widgets/components/liquid_glass_segmented_control.dart'
    show LiquidGlassSegmentedControl;
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import '../../core/platform/distribution_channel.dart';
import '../../features/themes/glass_rendering_mode.dart';
import '../../features/themes/theme_pack/theme_pack.dart';

/// Pages keep typed values (platforms, filters, scales); only the visual
/// segments and their material are translated to the upstream component.
class MusicGlassSegments<T extends Object> extends StatelessWidget {
  const MusicGlassSegments({
    required this.children,
    required this.onValueChanged,
    this.groupValue,
    this.proportionalWidth = false,
    this.expand = false,
    this.thumbColor = CupertinoColors.white,
    this.backgroundColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
    super.key,
  });
  final Map<T, Widget> children;
  final T? groupValue;
  final bool proportionalWidth;

  /// Makes the beta glass track fill its bounded parent while keeping every
  /// segment equal-width. Intrinsic controls retain their compact sizing.
  final bool expand;
  final ValueChanged<T?> onValueChanged;
  final Color thumbColor;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bikini = hasBikiniTheme(context);
    final trackColor = bikini
        ? colors.surfaceContainerHighest
        : backgroundColor;
    final selectionColor = bikini ? colors.primaryContainer : thumbColor;
    if (!DistributionChannel.isBeta) {
      return CupertinoSlidingSegmentedControl<T>(
        groupValue: groupValue,
        children: children,
        onValueChanged: onValueChanged,
        thumbColor: selectionColor,
        backgroundColor: trackColor ?? CupertinoColors.tertiarySystemFill,
        padding: padding,
        proportionalWidth: proportionalWidth,
      );
    }
    final keys = children.keys.toList();
    if (keys.length < 2) {
      return children.values.firstOrNull ?? const SizedBox.shrink();
    }
    final dark = theme.brightness == Brightness.dark;
    final textStyle = DefaultTextStyle.of(context).style;
    var cell = 48.0;
    for (final child in children.values) {
      if (child is Text) {
        final painter = TextPainter(
          text: TextSpan(text: child.data, style: textStyle.merge(child.style)),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
        )..layout();
        cell = math.max(cell, painter.width + 24);
        painter.dispose();
      }
    }
    final lite =
        GlassRenderingModeScope.of(context) == GlassRenderingMode.performance;
    return LayoutBuilder(
      builder: (context, bounds) => LiquidGlassSegmentedControl(
        segments: [
          for (var i = 0; i < keys.length; i++)
            children[keys[i]] is Text
                ? (children[keys[i]] as Text).data ?? ''
                : '选项 ${i + 1}',
        ],
        selectedIndex: math.max(
          0,
          groupValue == null ? 0 : keys.indexOf(groupValue as T),
        ),
        onChanged: (index) => onValueChanged(keys[index]),
        width: math.min(
          expand && bounds.hasBoundedWidth
              ? bounds.maxWidth
              : cell * keys.length + 8,
          bounds.hasBoundedWidth ? bounds.maxWidth : double.infinity,
        ),
        height: math.max(34, MediaQuery.textScalerOf(context).scale(14) + 18),
        style: easy.LiquidGlassStyle(
          liteGlass: lite,
          blur: lite ? 0 : 2,
          color:
              trackColor ??
              (dark ? const Color(0xC42C2C2E) : const Color(0xB3F2F2F7)),
          shape: const easy.LiquidGlassShape.continuousRoundedRectangle(
            cornerRadius: 12,
          ),
          shadow: lite
              ? null
              : const easy.LiquidGlassShadow(
                  blur: 3,
                  opacity: .08,
                  offset: Offset(0, 1),
                  insideGlass: false,
                ),
        ),
        selectionColor: selectionColor,
        foregroundColor: colors.onSurface,
        selectionDuration: PlayerMotionPolicy.durationOf(
          context,
          const Duration(milliseconds: 220),
        ),
        segmentBuilder: (_, index, selected, color) => DefaultTextStyle.merge(
          style: TextStyle(
            color: selected && bikini
                ? colors.onPrimaryContainer
                : selected &&
                      ThemeData.estimateBrightnessForColor(selectionColor) ==
                          Brightness.light
                ? const Color(0xFF1C1C1E)
                : color,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
          child: children[keys[index]]!,
        ),
      ),
    );
  }
}
