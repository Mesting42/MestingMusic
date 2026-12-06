import 'package:flutter/material.dart';

/// Windows type roles follow the MeloX desktop hierarchy in logical pixels.
/// The bundled variable faces cover both Latin and Chinese text at each weight.
abstract final class DesktopMusicTypography {
  static const fontFamily = 'StageInter';
  static const fontFamilyFallback = [
    'StageSansSC',
    'Segoe UI',
    'Microsoft YaHei',
    'sans-serif',
  ];

  static const pageTitle = TextStyle(
    fontSize: 32,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );
  static const sectionTitle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );
  static const navigation = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );
  static const accountName = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w600,
    height: 1.3,
  );

  static const trackTitle = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );
  static const metadata = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );
  static const detail = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );
  static const duration = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    fontFeatures: [FontFeature.tabularFigures()],
    height: 1.3,
  );

  static const dockTitle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );
  static const playerTitle = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );
  static const playerArtist = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.25,
  );
  static const queueTitle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// MeloX selects lyric sizes by pane width. The single-column player uses
  /// the compact size so a snapped window can still display several lines.
  static double lyricSize(double paneWidth, {required bool compact}) => compact
      ? 24
      : switch (paneWidth) {
          < 528 => 28,
          < 672 => 38,
          < 760 => 50,
          _ => 72,
        };

  static TextTheme textTheme({
    required Color primary,
    required Color secondary,
  }) {
    return TextTheme(
      displayLarge: pageTitle.copyWith(color: primary, fontSize: 40),
      displayMedium: pageTitle.copyWith(color: primary),
      displaySmall: pageTitle.copyWith(color: primary, fontSize: 28),
      headlineLarge: pageTitle.copyWith(color: primary, fontSize: 28),
      headlineMedium: sectionTitle.copyWith(color: primary),
      headlineSmall: sectionTitle.copyWith(color: primary, fontSize: 20),
      titleLarge: playerTitle.copyWith(
        color: primary,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: accountName.copyWith(color: primary, fontSize: 15),
      titleSmall: accountName.copyWith(color: primary),
      bodyLarge: trackTitle.copyWith(color: primary, fontSize: 15),
      bodyMedium: trackTitle.copyWith(color: primary),
      bodySmall: detail.copyWith(color: secondary),
      labelLarge: navigation.copyWith(
        color: primary,
        fontWeight: FontWeight.w500,
      ),
      labelMedium: metadata.copyWith(
        color: secondary,
        fontWeight: FontWeight.w500,
      ),
      labelSmall: metadata.copyWith(color: secondary),
    );
  }
}
