import 'package:flutter/material.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../themes/music_theme_tokens.dart';
import '../../themes/theme_pack/theme_pack.dart';

/// This player dressing owns its reading palette even inside an app theme pack.
/// The pack and saved light/dark preferences remain owned by their controllers.
ThemeData milkTeaPlayerTheme(ThemeData base) => base.copyWith(
  brightness: Brightness.light,
  colorScheme:
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFA85FEB),
        brightness: Brightness.light,
      ).copyWith(
        onSurface: const Color(0xFF172F4D),
        onSurfaceVariant: const Color(0xFF517279),
        surface: const Color(0xFF9BECEF),
        surfaceContainerLow: const Color(0xFFCAF8F5),
      ),
  extensions: [
    for (final extension in base.extensions.values)
      if (extension is! ThemePackMarker && extension is! MusicThemeTokens)
        extension,
    MusicThemeTokens.forBrightness(Brightness.light),
  ],
);

class MilkTeaPlayerBackground extends StatelessWidget {
  const MilkTeaPlayerBackground({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF7BDFE8), Color(0xFFA9F3F2), Color(0xFF7FE6E8)],
      ),
    ),
  );
}

/// The frame is separate from the album so every track keeps its real cover.
/// A separate page overlay owns the ambient falling decorations.
class MilkTeaArtwork extends StatelessWidget {
  const MilkTeaArtwork({required this.track, super.key});
  final Track track;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: LayoutBuilder(
      builder: (context, box) => Stack(
        key: const ValueKey('milk-tea-album-frame'),
        fit: StackFit.expand,
        children: [
          Positioned(
            left: box.maxWidth * .17,
            top: box.maxHeight * .18,
            width: box.maxWidth * .66,
            height: box.maxHeight * .62,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(box.maxWidth * .045),
              child: ArtworkImage(
                uri: track.coverAsset,
                width: 640,
                height: 640,
                fit: BoxFit.cover,
              ),
            ),
          ),
          Image.asset(
            'assets/images/player/milk-tea/frame-clean.png',
            fit: BoxFit.contain,
            cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .clamp(256, 1024)
                .round(),
            excludeFromSemantics: true,
          ),
        ],
      ),
    ),
  );
}
