import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../core/platform/windows_desktop.dart';
import '../../player/presentation/milk_tea_artwork.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/desktop_music_typography.dart';
import '../../themes/music_theme_tokens.dart';
import '../../themes/music_typography.dart';
import '../../themes/theme_pack/theme_pack.dart';

enum PlayerSurfaceAppearance {
  milkTea,
  waterLight,
  waterDark,
  waterDarkClassic,
  classic,
  dark,
}

final _playerThemes = Expando<Map<PlayerSurfaceAppearance, ThemeData>>(
  'player surface themes',
);
final _darkPlayerColors = ColorScheme.fromSeed(
  seedColor: BetaAppearance.blue,
  brightness: Brightness.dark,
).copyWith(primary: BetaAppearance.accent(Brightness.dark));

/// Opening a fresh player or changing its track should reuse the derived
/// theme. The parent ThemeData is the weak cache key for theme/font changes.
ThemeData playerAppearanceTheme(
  ThemeData parent,
  PlayerSurfaceAppearance appearance,
) {
  final cache = _playerThemes[parent] ??= {};
  return cache.putIfAbsent(appearance, () {
    if (appearance == PlayerSurfaceAppearance.milkTea) {
      return readablePlayerSurfaceTheme(milkTeaPlayerTheme(parent));
    }
    if (appearance == PlayerSurfaceAppearance.waterLight) {
      return readablePlayerSurfaceTheme(parent);
    }
    final classic =
        appearance == PlayerSurfaceAppearance.classic ||
        appearance == PlayerSurfaceAppearance.waterDarkClassic;
    final water =
        appearance == PlayerSurfaceAppearance.waterDark ||
        appearance == PlayerSurfaceAppearance.waterDarkClassic;
    final dark = parent.copyWith(
      brightness: Brightness.dark,
      extensions: [
        for (final extension in parent.extensions.values)
          if (extension is! MusicThemeTokens) extension,
        MusicThemeTokens.forBrightness(Brightness.dark),
      ],
      colorScheme: _darkPlayerColors,
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: classic
              ? const Color(0x66000000)
              : Colors.transparent,
          minimumSize: const Size(48, 48),
        ),
      ),
    );
    return readablePlayerSurfaceTheme(
      water ? applyAppThemePack(dark, AppThemePack.bikiniBottom) : dark,
    );
  });
}

/// Player overlays capture this theme. Changing only brightness/colorScheme
/// retains light-theme TextTheme/ListTileTheme ink on the dark glass surface.
ThemeData readablePlayerSurfaceTheme(ThemeData base) {
  final tokens = MusicThemeTokens.forBrightness(base.brightness);
  final scheme = base.colorScheme;
  final desktop = isWindowsDesktop;
  final textTheme = base.textTheme.merge(
    desktop
        ? DesktopMusicTypography.textTheme(
            primary: tokens.textPrimary,
            secondary: tokens.textSecondary,
          )
        : MusicTypography.textTheme(
            primary: tokens.textPrimary,
            secondary: tokens.textSecondary,
          ),
  );
  final body = desktop ? textTheme.bodyMedium! : MusicTypography.body;
  final navigation = desktop ? textTheme.titleSmall! : MusicTypography.headline;
  final largeTitle = desktop
      ? textTheme.displayMedium!
      : MusicTypography.largeTitle;
  return base.copyWith(
    textTheme: textTheme,
    primaryTextTheme: base.primaryTextTheme.apply(
      bodyColor: tokens.textPrimary,
      displayColor: tokens.textPrimary,
    ),
    iconTheme: base.iconTheme.copyWith(color: tokens.textSecondary),
    primaryIconTheme: base.primaryIconTheme.copyWith(color: tokens.textPrimary),
    listTileTheme: base.listTileTheme.copyWith(
      textColor: tokens.textPrimary,
      iconColor: tokens.textSecondary,
      titleTextStyle: base.listTileTheme.titleTextStyle?.copyWith(
        color: tokens.textPrimary,
      ),
      subtitleTextStyle: base.listTileTheme.subtitleTextStyle?.copyWith(
        color: tokens.textSecondary,
      ),
    ),
    dividerColor: tokens.border,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: base.brightness,
      primaryColor: scheme.primary,
      textTheme: CupertinoTextThemeData(
        textStyle: body.copyWith(color: tokens.textPrimary),
        actionTextStyle: body.copyWith(color: scheme.primary),
        navTitleTextStyle: navigation.copyWith(color: tokens.textPrimary),
        navLargeTitleTextStyle: largeTitle.copyWith(color: tokens.textPrimary),
      ),
    ),
  );
}
