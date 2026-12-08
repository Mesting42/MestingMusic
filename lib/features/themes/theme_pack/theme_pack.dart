import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/persistence/app_preferences.dart';
import '../music_theme_tokens.dart';

/// Application decoration is independent of accounts, player layout, progress
/// characters and the existing light/dark preference. Removing a pack restores
/// those choices without rewriting any of their preference documents.
enum AppThemePack { original, bikiniBottom }

const themePackPreferenceKey = 'music_application_theme_pack_v1';
const bikiniCharactersAsset = 'assets/themes/bikini_bottom/characters.png';
const bikiniScenesAsset = 'assets/themes/bikini_bottom/scenes.png';
const bikiniShorePosesAsset = 'assets/themes/bikini_bottom/shore-poses.png';

class AppThemePackController extends Notifier<AppThemePack> {
  Future<void> _pending = Future.value();
  bool _alive = true;

  @override
  AppThemePack build() {
    _alive = true;
    ref.onDispose(() => _alive = false);
    final saved = ref
        .watch(sharedPreferencesProvider)
        .getString(themePackPreferenceKey);
    return AppThemePack.values.firstWhere(
      (pack) => pack.name == saved,
      orElse: () => AppThemePack.original,
    );
  }

  /// Publish only durable selections. A failed write leaves the current pack
  /// intact, and a later selection can still proceed after that failure.
  Future<void> select(AppThemePack pack) {
    final preferences = ref.read(sharedPreferencesProvider);
    final operation = _pending.then((_) async {
      if (!await preferences.setString(themePackPreferenceKey, pack.name)) {
        throw StateError('主题暂未保存，请重试');
      }
      if (_alive) state = pack;
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}

final appThemePackProvider =
    NotifierProvider<AppThemePackController, AppThemePack>(
      AppThemePackController.new,
    );

/// Mark copied/local themes too, without importing account repositories into
/// the visual layer. Functional error/favorite/success colors are untouched.
class ThemePackMarker extends ThemeExtension<ThemePackMarker> {
  const ThemePackMarker();
  @override
  ThemePackMarker copyWith() => this;
  @override
  ThemePackMarker lerp(covariant ThemePackMarker? other, double t) => this;
}

bool hasBikiniTheme(BuildContext context) =>
    Theme.of(context).extension<ThemePackMarker>() != null;

ThemeData applyAppThemePack(ThemeData base, AppThemePack pack) {
  if (pack == AppThemePack.original) return base;
  final dark = base.brightness == Brightness.dark;
  final sand = dark ? const Color(0xFF142E38) : const Color(0xFFFFF4D9);
  final card = dark ? const Color(0xFF1C3C47) : const Color(0xFFFFFAED);
  final accent = dark ? const Color(0xFFFFD65B) : const Color(0xFF966000);
  final tokens =
      (base.extension<MusicThemeTokens>() ??
              MusicThemeTokens.forBrightness(base.brightness))
          .copyWith(
            glass: card.withValues(alpha: .94),
            glassStrong: card,
            glassSubtle: card.withValues(alpha: .9),
            border: accent.withValues(alpha: .16),
            borderStrong: accent.withValues(alpha: .3),
          );
  final scheme = base.colorScheme.copyWith(
    primary: accent,
    onPrimary: dark ? const Color(0xFF192D35) : Colors.white,
    primaryContainer: dark ? const Color(0xFF544523) : const Color(0xFFFFE08B),
    onPrimaryContainer: dark
        ? const Color(0xFFFFF3CE)
        : const Color(0xFF493000),
    secondary: dark ? const Color(0xFF65DCE8) : const Color(0xFF00657B),
    surface: sand,
    surfaceContainerLowest: sand,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: card,
    surfaceContainerHighest: dark
        ? const Color(0xFF294B55)
        : const Color(0xFFFFECC2),
    surfaceTint: Colors.transparent,
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: sand,
    cardColor: card,
    canvasColor: sand,
    dialogTheme: base.dialogTheme.copyWith(backgroundColor: card),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(backgroundColor: card),
    popupMenuTheme: base.popupMenuTheme.copyWith(color: card),
    listTileTheme: base.listTileTheme.copyWith(
      iconColor: accent,
      selectedColor: scheme.onPrimaryContainer,
      selectedTileColor: scheme.primaryContainer,
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      hintStyle: (base.inputDecorationTheme.hintStyle ?? const TextStyle())
          .copyWith(color: scheme.onSurfaceVariant),
    ),
    dividerColor: tokens.border,
    dividerTheme: base.dividerTheme.copyWith(color: tokens.border),
    splashColor: accent.withValues(alpha: .12),
    highlightColor: accent.withValues(alpha: .08),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: accent,
      thumbColor: accent,
    ),
    cupertinoOverrideTheme: base.cupertinoOverrideTheme?.copyWith(
      primaryColor: accent,
    ),
    extensions: [
      for (final value in base.extensions.values)
        if (value is! MusicThemeTokens && value is! ThemePackMarker) value,
      tokens,
      const ThemePackMarker(),
    ],
  );
}
