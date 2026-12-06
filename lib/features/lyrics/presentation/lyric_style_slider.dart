import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Keep lyric settings on the same track and capsule thumb as My Style.
class LyricStyleSlider extends StatelessWidget {
  const LyricStyleSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.onChangeEnd,
    super.key,
  });

  final String label;
  final double value, min, max;
  final int? divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      child: GlassSlider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        quality: GlassQuality.standard,
        useOwnLayer: true,
        activeColor: colors.primary,
        inactiveColor: colors.outlineVariant,
        thumbRadius: 11,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}
