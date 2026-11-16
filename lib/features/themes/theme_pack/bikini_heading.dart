import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'bikini_scene.dart';
import 'theme_pack.dart';

/// The title remains in the normal scroll and hit-test order. The scene fills
/// the same space behind it, so neither the status inset nor the title gets a
/// second spacer above the art.
class BikiniHeading extends StatelessWidget {
  const BikiniHeading({required this.scene, required this.child, super.key});

  final BikiniScene scene;
  final Widget child;

  static bool enabled(BuildContext context) =>
      hasBikiniTheme(context) && MediaQuery.viewInsetsOf(context).bottom == 0;

  @override
  Widget build(BuildContext context) {
    if (!enabled(context)) return child;
    final media = MediaQuery.of(context);
    final scenery = math
        .min(media.size.width * .24, media.size.height * .17)
        .clamp(56.0, 116.0);
    return Stack(
      children: [
        Positioned.fill(
          child: BikiniSceneView(
            scene: scene,
            layout: BikiniSceneLayout.heading,
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: media.padding.top + 4, bottom: scenery),
          child: child,
        ),
      ],
    );
  }
}
