import 'package:flutter/material.dart';

import '../domain/platform_session.dart';

/// Brand fills are sampled from the bundled publisher artwork so the login
/// actions and their glyphs share one visual source of truth.
Color platformBrandColor(MusicPlatform platform) => switch (platform) {
  MusicPlatform.kugou => const Color(0xFF0063FF),
  MusicPlatform.netease => const Color(0xFFFF2501),
  MusicPlatform.qishui => Colors.black,
};

/// App Store artwork supplied by the three publishers, used to identify the
/// destination platform. It is bundled so switching also works offline.
class PlatformAppIcon extends StatelessWidget {
  const PlatformAppIcon(
    this.platform, {
    this.size = 27,
    this.glyphOnly = false,
    super.key,
  });
  final MusicPlatform platform;
  final double size;
  final bool glyphOnly;

  @override
  Widget build(BuildContext context) {
    final asset = glyphOnly
        ? 'assets/images/platform-${platform.name}-glyph.png'
        : 'assets/images/platform-${platform.name}.jpg';
    final image = Image.asset(
      asset,
      width: size,
      height: size,
      excludeFromSemantics: true,
      fit: BoxFit.contain,
    );
    return glyphOnly
        ? image
        : ClipRRect(borderRadius: BorderRadius.circular(7), child: image);
  }
}

/// Keeps the platform color on the mark while leaving its background clear.
class PlatformSwitchMark extends StatelessWidget {
  const PlatformSwitchMark(this.platform, {this.size = 30, super.key});

  final MusicPlatform platform;
  final double size;

  @override
  Widget build(BuildContext context) {
    final mark = PlatformAppIcon(platform, size: size, glyphOnly: true);
    return platform == MusicPlatform.qishui
        ? mark
        : ColorFiltered(
            colorFilter: ColorFilter.mode(
              platformBrandColor(platform),
              BlendMode.srcIn,
            ),
            child: mark,
          );
  }
}
