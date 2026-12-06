import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as glass;

/// Windows switch with a press-to-lift glass thumb and an accessible fallback.
class DesktopMusicSwitch extends StatelessWidget {
  const DesktopMusicSwitch({
    required this.value,
    required this.onChanged,
    required this.activeColor,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    if (!highContrast && !MediaQuery.disableAnimationsOf(context)) {
      return _DesktopLiftSwitch(
        value: value,
        onChanged: onChanged,
        activeColor: activeColor,
      );
    }
    final enabled = onChanged != null;
    final track = _trackDecoration(colors, highContrast: highContrast);

    return SizedBox(
      width: 59,
      height: 39,
      child: Stack(
        alignment: Alignment.center,
        children: [
          IgnorePointer(
            child: AnimatedContainer(
              width: 51,
              height: 31,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              decoration: track,
            ),
          ),
          CupertinoSwitch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: Colors.transparent,
            inactiveTrackColor: Colors.transparent,
            thumbColor: const Color(0xfff7faff),
            inactiveThumbColor: dark
                ? const Color(0xffe2e6ed)
                : const Color(0xfff4f7fa),
            focusColor: colors.primary.withValues(alpha: enabled ? .65 : 0),
          ),
        ],
      ),
    );
  }

  BoxDecoration _trackDecoration(
    ColorScheme colors, {
    required bool highContrast,
  }) {
    final dark = colors.brightness == Brightness.dark;
    final enabled = onChanged != null;
    final base = value
        ? activeColor
        : dark
        ? const Color(0xff3a3e46)
        : const Color(0xffcbd3de);
    final track = enabled ? base : Color.lerp(colors.surface, base, .52)!;
    final white = const Color(0xfff5f9ff);
    final top = Color.lerp(track, white, value ? .35 : (dark ? .20 : .63))!;
    final bottom = Color.lerp(track, const Color(0xff13263f), .21)!;
    final rim = Color.lerp(track, dark ? white : const Color(0xff54637b), .31)!;

    return BoxDecoration(
      borderRadius: const BorderRadius.all(Radius.circular(15.5)),
      color: highContrast ? track : null,
      border: Border.all(
        color: highContrast ? colors.onSurface : rim,
        width: highContrast ? 1.4 : .8,
      ),
      // The upper glint reads as a polished bevel at switch size. The track
      // stays one shape throughout a drag, so there is no second frosted box.
      gradient: highContrast
          ? null
          : LinearGradient(
              begin: const Alignment(-.45, -1),
              end: const Alignment(.35, 1),
              colors: [top, track, bottom],
              stops: const [0, .44, 1],
            ),
    );
  }
}

/// Adds desktop focus and switch semantics around the track and lens.
/// The widget that owns the setting still receives one boolean per action.
class _DesktopLiftSwitch extends StatefulWidget {
  const _DesktopLiftSwitch({
    required this.value,
    required this.onChanged,
    required this.activeColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  @override
  State<_DesktopLiftSwitch> createState() => _DesktopLiftSwitchState();
}

class _DesktopLiftSwitchState extends State<_DesktopLiftSwitch> {
  // Leave the existing settings row in charge of alignment. The pressed
  // pill overhangs the track within the row's horizontal padding.
  static const _layout = glass.LiquidGlassSwitchLayout(
    width: 62,
    height: 28,
    thumbWidth: 38,
    thumbHeight: 24,
    expandedThumbWidth: 58,
    expandedThumbHeight: 36,
    pinchedHeight: 21,
    overshootRoom: 3,
  );
  static const _thumb = glass.LiquidGlassStyle(
    shape: glass.LiquidGlassShape.roundedRectangle(),
    specular: glass.LiquidGlassLight.specular(
      thickness: 2.5,
      angle: 54,
      intensity: .85,
      oppositeIntensity: .76,
    ),
    glow: glass.LiquidGlassLight.glow(thickness: 4, intensity: .22),
    shadow: glass.LiquidGlassShadow(blur: 3, opacity: .14, inset: 2),
    refractionIndex: 1.045,
    refractionWidth: 6,
    dispersion: 1.05,
  );

  bool _showFocus = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final gray = dark ? const Color(0x5c787880) : const Color(0x33787878);
    void toggle() => widget.onChanged?.call(!widget.value);

    return Semantics(
      enabled: enabled,
      toggled: widget.value,
      onTap: enabled ? toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (show) => setState(() => _showFocus = show),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              toggle();
              return null;
            },
          ),
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: StadiumBorder(
              side: _showFocus && enabled
                  ? BorderSide(color: colors.primary, width: 1.5)
                  : BorderSide.none,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5.5),
            child: IgnorePointer(
              ignoring: !enabled,
              child: Transform.flip(
                flipX: Directionality.of(context) == TextDirection.rtl,
                child: glass.LiquidGlassSwitch(
                  value: widget.value,
                  onChanged: (value) => widget.onChanged?.call(value),
                  activeColor: enabled
                      ? widget.activeColor
                      : Color.lerp(colors.surface, widget.activeColor, .45)!,
                  inactiveColor: enabled
                      ? gray
                      : gray.withValues(alpha: gray.a / 2),
                  thumbColor: enabled
                      ? const Color(0xfffdfdfd)
                      : colors.surfaceContainerHigh,
                  layout: _layout,
                  style: _thumb,
                  pixelRatio: .85,
                  enableSkiaRefraction: true,
                  commitOnRelease: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
