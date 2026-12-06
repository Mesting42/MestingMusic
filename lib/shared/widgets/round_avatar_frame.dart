import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Keep the circular crop square when a compact row limits only its height.
class RoundAvatarFrame extends StatelessWidget {
  const RoundAvatarFrame({required this.size, required this.child, super.key});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final side = math.min(size, math.min(bounds.maxWidth, bounds.maxHeight));
      return Align(
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox.square(
          dimension: side,
          child: ClipOval(child: child),
        ),
      );
    },
  );
}
