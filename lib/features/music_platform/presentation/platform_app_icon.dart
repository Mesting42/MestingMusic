import 'package:flutter/material.dart';

import '../domain/platform_session.dart';

/// Brand fills are sampled from the bundled publisher artwork so the login
/// actions and their glyphs share one visual source of truth.
Color platformBrandColor(MusicPlatform platform) => switch (platform) {
  MusicPlatform.kugou => const Color(0xFF0063FF),
  MusicPlatform.netease => const Color(0xFFFF2501),
  MusicPlatform.qishui => Colors.black,
};

/// Windows fills and light-surface glyphs retain enough contrast with their
/// surroundings. Dark-surface glyphs use brighter shades of the same hues.
Color desktopPlatformControlColor(
  MusicPlatform platform, {
  bool darkBackdrop = false,
}) => switch (platform) {
  MusicPlatform.netease =>
    darkBackdrop ? const Color(0xFFFF5348) : const Color(0xFFD90000),
  MusicPlatform.kugou when darkBackdrop => const Color(0xFF62A7FF),
  _ => platformBrandColor(platform),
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

/// Bundled silhouettes identify the platform on a quiet neutral surface.
class DesktopEntryPlatformMark extends StatelessWidget {
  const DesktopEntryPlatformMark(this.platform, {super.key});

  final MusicPlatform platform;

  @override
  Widget build(BuildContext context) => PlatformSwitchMark(platform, size: 23);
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
