import 'package:flutter/widgets.dart';

import 'theme_pack.dart';

/// Static atlas frames for inline decoration. Each frame occupies its own
/// layout slot and never participates in the parent's hit testing.
enum BikiniCharacter { spongeBob, patrick, squidward, recliningPatrick }

class BikiniCharacterBadge extends StatelessWidget {
  const BikiniCharacterBadge(this.character, {required this.size, super.key});

  final BikiniCharacter character;
  final double size;

  @override
  Widget build(BuildContext context) {
    final reclining = character == BikiniCharacter.recliningPatrick;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: SizedBox.square(
          dimension: size,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              maxWidth: size * (reclining ? 3 : 4),
              maxHeight: size * (reclining ? 1 : 3),
              child: Transform.translate(
                offset: Offset(0, reclining ? 0 : -size * character.index),
                child: Image.asset(
                  reclining ? bikiniShorePosesAsset : bikiniCharactersAsset,
                  width: size * (reclining ? 3 : 4),
                  height: size * (reclining ? 1 : 3),
                  fit: BoxFit.fill,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
