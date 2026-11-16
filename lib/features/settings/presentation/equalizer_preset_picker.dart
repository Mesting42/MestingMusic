import '../../../shared/widgets/beta_selection_controls.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../themes/music_typography.dart';

/// Equal-width cells keep the sliders steady. Unselected labels stay centered
/// because only the selected preset takes up space for a checkmark.
class EqualizerPresetPicker extends StatelessWidget {
  const EqualizerPresetPicker({
    required this.names,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final Iterable<String> names;
  final String selected;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final style = theme.textTheme.labelLarge!
          .merge(theme.chipTheme.labelStyle)
          .copyWith(fontSize: MusicTypography.footnoteSize);
      var labelWidth = 0.0;
      for (final name in names) {
        final painter = TextPainter(
          text: TextSpan(text: name, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        labelWidth = math.max(labelWidth, painter.width);
        painter.dispose();
      }
      const gap = 8.0;
      // Leave enough width for the longest label when it is selected so
      // changing presets keeps the same columns, including with large text.
      final minimumWidth = labelWidth + 48;
      final columns = math.max(
        1,
        ((constraints.maxWidth + gap) / (minimumWidth + gap)).floor(),
      );
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final name in names)
            SizedBox(
              width: width,
              child: BetaSelectionChip(
                key: ValueKey('equalizer-preset-$name'),
                label: Text(name),
                labelStyle: style,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                selected: selected == name,
                onSelected: onSelected == null
                    ? null
                    : (_) => onSelected!(name),
              ),
            ),
        ],
      );
    },
  );
}
