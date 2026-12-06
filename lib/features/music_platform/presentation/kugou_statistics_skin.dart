import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/persistence/app_preferences.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../themes/music_typography.dart';
import '../../themes/music_theme_tokens.dart';

/// The official report has two V2 palettes and a separate magazine layout.
/// These colors come from the report's skin_normal_v2 / skin_black_v2 /
/// skin_magazine CSS. The saved enum names remain compatible with 1.1.17.
enum KugouStatisticsSkin {
  standard('默认皮肤'),
  dark('暗黑皮肤'),
  magazine('杂志风皮肤');

  const KugouStatisticsSkin(this.label);
  final String label;

  bool get isMagazine => this == magazine;
  bool get isDark => this == dark;
  bool get isDarkSurface => isDark || isMagazine;
  Color get pageColor => switch (this) {
    standard => const Color(0xFFE7F1F5),
    dark => const Color(0xFF05080D),
    magazine => const Color(0xFF061923),
  };
  Color get moduleColor => switch (this) {
    standard => Colors.white,
    dark => const Color(0xFF252A32),
    magazine => const Color(0xFF0E2B39),
  };
  Color get summaryColor => switch (this) {
    standard => Colors.white,
    dark => const Color(0xFF20252D),
    magazine => const Color(0xFF0B2430),
  };
  Color get ink => isDarkSurface ? Colors.white : const Color(0xFF12161C);
  Color get mutedInk => switch (this) {
    standard => const Color(0xFF4B5866),
    dark => const Color(0xFFB9C1CC),
    magazine => const Color(0xFFB8CDD5),
  };
  Color get accent => switch (this) {
    standard => const Color(0xFF0059B5),
    dark => const Color(0xFF6BB7FF),
    magazine => const Color(0xFFFFD75A),
  };
  Color get dateBackground => switch (this) {
    standard => Colors.white.withValues(alpha: .42),
    dark => Colors.white.withValues(alpha: .14),
    magazine => Colors.white.withValues(alpha: .16),
  };
  LinearGradient get backdrop => switch (this) {
    standard => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFB3D6FB), Color(0xFFA2DCFF), Color(0x00FFFFFF)],
      stops: [0, .35, 1],
    ),
    dark => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0x87009DFF), Color(0x00009DFF)],
    ),
    magazine => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF001D2F), Color(0xFF004269)],
    ),
  };

  ThemeData theme(ThemeData base) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF0077FF),
          brightness: isDarkSurface ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: accent,
          onPrimary: isDarkSurface ? Colors.black : Colors.white,
          surface: pageColor,
          surfaceContainerLow: moduleColor,
          onSurface: ink,
          onSurfaceVariant: mutedInk,
        );
    return base.copyWith(
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      textTheme: base.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      primaryTextTheme: base.primaryTextTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      iconTheme: base.iconTheme.copyWith(color: scheme.onSurfaceVariant),
      primaryIconTheme: base.primaryIconTheme.copyWith(color: scheme.onSurface),
      // Date pickers share this theme, including their manual-entry mode.
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: scheme.surfaceContainerHighest,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: scheme.outline),
        ),
      ),
      // The host also pins IconButton colors. A light report over a dark app
      // must keep its close and action icons visible on report surfaces.
      iconButtonTheme: IconButtonThemeData(
        style: (base.iconButtonTheme.style ?? const ButtonStyle()).copyWith(
          backgroundColor: WidgetStatePropertyAll(
            scheme.onSurface.withValues(alpha: .06),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: .38)
                : scheme.onSurface,
          ),
        ),
      ),
      // ListTile inherits explicit title/subtitle colors from the app even
      // when this page selects the opposite brightness. Rebind its color
      // roles here so every report panel uses its own skin consistently.
      listTileTheme: base.listTileTheme.copyWith(
        textColor: scheme.onSurface,
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle:
            (base.listTileTheme.titleTextStyle ?? MusicTypography.headline)
                .copyWith(color: scheme.onSurface),
        subtitleTextStyle:
            (base.listTileTheme.subtitleTextStyle ??
                    MusicTypography.subheadline)
                .copyWith(color: scheme.onSurfaceVariant),
        leadingAndTrailingTextStyle:
            (base.listTileTheme.leadingAndTrailingTextStyle ??
                    MusicTypography.subheadline)
                .copyWith(color: scheme.onSurfaceVariant),
      ),
      extensions: [
        for (final extension in base.extensions.values)
          if (extension is! MusicThemeTokens) extension,
        MusicThemeTokens.forBrightness(scheme.brightness),
      ],
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: scheme.brightness,
        primaryColor: scheme.primary,
      ),
    );
  }
}

const kugouStatisticsSkinPreferenceKey = 'kugou_statistics_skin_v1';
final kugouStatisticsSkinProvider =
    NotifierProvider<KugouStatisticsSkinPreference, KugouStatisticsSkin>(
      KugouStatisticsSkinPreference.new,
    );

class KugouStatisticsSkinPreference extends Notifier<KugouStatisticsSkin> {
  @override
  KugouStatisticsSkin build() {
    final saved = ref
        .read(sharedPreferencesProvider)
        .getString(kugouStatisticsSkinPreferenceKey);
    return KugouStatisticsSkin.values.firstWhere(
      (skin) => skin.name == saved,
      orElse: () => KugouStatisticsSkin.standard,
    );
  }

  Future<void> select(KugouStatisticsSkin value) async {
    final saved = await ref
        .read(sharedPreferencesProvider)
        .setString(kugouStatisticsSkinPreferenceKey, value.name);
    if (!saved) throw StateError('Unable to save report appearance');
    state = value;
  }
}

class KugouStatisticsAppearance extends InheritedWidget {
  const KugouStatisticsAppearance({
    required this.skin,
    required super.child,
    super.key,
  });
  final KugouStatisticsSkin skin;
  static KugouStatisticsSkin? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<KugouStatisticsAppearance>()
      ?.skin;
  static KugouStatisticsSkin of(BuildContext context) =>
      maybeOf(context) ?? KugouStatisticsSkin.standard;
  @override
  bool updateShouldNotify(KugouStatisticsAppearance oldWidget) =>
      skin != oldWidget.skin;
}

/// Local preview keeps the current report mounted and commits only on Done.
Future<KugouStatisticsSkin?> chooseKugouStatisticsSkin(
  BuildContext context,
  KugouStatisticsSkin current, {
  required ThemeData baseTheme,
}) => showLiquidGlassBottomSheet<KugouStatisticsSkin>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  desktopCloseButton: false,
  themeBuilder: (_) => KugouStatisticsSkin.standard.theme(baseTheme),
  surfaceColor: Colors.white,
  blurSigma: 0,
  showTopHighlight: false,
  showDecorativeGlow: false,
  borderRadius: BorderRadius.circular(8),
  builder: (_) => _SkinPicker(current: current, baseTheme: baseTheme),
);

class _SkinPicker extends StatefulWidget {
  const _SkinPicker({required this.current, required this.baseTheme});
  final KugouStatisticsSkin current;
  final ThemeData baseTheme;
  @override
  State<_SkinPicker> createState() => _SkinPickerState();
}

class _SkinPickerState extends State<_SkinPicker> {
  late KugouStatisticsSkin _selected = widget.current;
  @override
  Widget build(BuildContext context) => Theme(
    data: KugouStatisticsSkin.standard.theme(widget.baseTheme),
    child: Builder(
      builder: (context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          8,
          22,
          22 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 40),
                const Expanded(
                  child: Text(
                    '个性换肤',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.black,
                      fontSize: 18,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: '关闭皮肤选择',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(CupertinoIcons.xmark, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 22),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = (constraints.maxWidth - 24) / 3;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final skin in KugouStatisticsSkin.values)
                      SizedBox(
                        width: width,
                        child: _SkinPreview(
                          skin: skin,
                          baseTheme: widget.baseTheme,
                          selected: skin == _selected,
                          onPressed: () => setState(() => _selected = skin),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 22),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: KugouStatisticsSkin.standard.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              onPressed: () => Navigator.pop(context, _selected),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SkinPreview extends StatelessWidget {
  const _SkinPreview({
    required this.skin,
    required this.baseTheme,
    required this.selected,
    required this.onPressed,
  });
  final KugouStatisticsSkin skin;
  final ThemeData baseTheme;
  final bool selected;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final theme = skin.theme(baseTheme);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      label: skin.label,
      child: TextButton(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: onPressed,
        child: Column(
          children: [
            Container(
              height: 164,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: skin.pageColor,
                gradient: skin.isMagazine ? null : skin.backdrop,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF0077FF)
                      : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 5,
                        backgroundColor: scheme.onSurface.withValues(alpha: .3),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          height: 3,
                          color: scheme.onSurface.withValues(alpha: .5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 5,
                    color: scheme.onSurface.withValues(alpha: .15),
                  ),
                  const SizedBox(height: 8),
                  if (!skin.isMagazine) ...[
                    Row(
                      children: [
                        for (final color in const [
                          Color(0xFFBB80BD),
                          Color(0xFF5BAAC7),
                          Color(0xFF41679F),
                        ])
                          Expanded(
                            child: AspectRatio(
                              aspectRatio: .9,
                              child: ColoredBox(color: color),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                  ],
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: skin.moduleColor,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      alignment: Alignment.bottomCenter,
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final height in [16.0, 32.0, 24.0, 41.0])
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: Container(
                                  height: height,
                                  decoration: BoxDecoration(
                                    color: skin.isMagazine
                                        ? Colors.white
                                        : const Color(0xFF0077FF),
                                    borderRadius: BorderRadius.circular(1),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(height: 16, color: skin.moduleColor),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              skin.label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: MusicTypography.captionSize,
                color: selected ? const Color(0xFF0077FF) : Colors.black,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
