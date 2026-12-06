// Build flavor is immutable; Stable deliberately retains Flutter state.
// ignore_for_file: no_logic_in_create_state
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../app/windows/desktop_music_switch.dart';
import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';

/// Preserve the public Slider value/callback contract, including scrubbing
/// start/end, while the music interface uses the shared Easy-backed control.
/// Stable keeps Flutter's original state implementation.
class MusicSlider extends Slider {
  const MusicSlider({
    super.key,
    required super.value,
    required super.onChanged,
    super.onChangeStart,
    super.onChangeEnd,
    super.min,
    super.max,
    super.divisions,
    super.label,
    super.activeColor,
    super.inactiveColor,
    super.thumbColor,
    super.padding,
    super.semanticFormatterCallback,
    this.preserveCustomTrack = false,
    this.absoluteScrub = false,
    this.keepGlassWhenDisabled = false,
  });

  final bool preserveCustomTrack, absoluteScrub, keepGlassWhenDisabled;

  // A build flavor is fixed for the process; Stable retains Flutter state.
  @override
  State<Slider> createState() =>
      DistributionChannel.isBeta ? _MusicSliderState() : super.createState();
}

class _MusicSliderState extends State<Slider> {
  @override
  Widget build(BuildContext context) {
    final theme = SliderTheme.of(context);
    // Themes can switch while this slider remains mounted. Use a child
    // Material slider only for the character rail, so shape changes have
    // their own state without replacing the page's scrub controller.
    if ((widget as MusicSlider).preserveCustomTrack) {
      return Slider(
        value: widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        label: widget.label,
        onChanged: widget.onChanged,
        onChangeStart: widget.onChangeStart,
        onChangeEnd: widget.onChangeEnd,
        semanticFormatterCallback: widget.semanticFormatterCallback,
        activeColor: widget.activeColor,
        inactiveColor: widget.inactiveColor,
        thumbColor: widget.thumbColor,
        padding: widget.padding,
      );
    }
    return Padding(
      padding: widget.padding ?? EdgeInsets.zero,
      child: GlassSlider(
        value: widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        label: widget.label,
        onChanged: widget.onChanged,
        onChangeStart: widget.onChangeStart,
        onChangeEnd: widget.onChangeEnd,
        semanticFormatterCallback: widget.semanticFormatterCallback,
        activeColor: widget.activeColor ?? theme.activeTrackColor,
        inactiveColor: widget.inactiveColor ?? theme.inactiveTrackColor,
        thumbColor: widget.thumbColor ?? Colors.white,
        // The player scrubber is a high-frequency control. Keep its thumb
        // legible and optically stable instead of bending the artwork beneath
        // it into a second glass capsule.
        thumbRadius: 8,
        thumbShadow: const [],
        interactionBehavior: GlassInteractionBehavior.none,
        style: const easy.LiquidGlassStyle(
          refractionIndex: 1,
          refractionWidth: 0,
          magnification: 1,
          dispersion: 0,
        ),
        trackHeight: theme.trackHeight ?? 4,
        absoluteScrub: (widget as MusicSlider).absoluteScrub,
        keepGlassWhenDisabled: (widget as MusicSlider).keepGlassWhenDisabled,
      ),
    );
  }
}

/// The row and its persistence callback remain owned by their original page.
class MusicSwitch extends CupertinoSwitch {
  const MusicSwitch({
    super.key,
    required super.value,
    required super.onChanged,
    super.activeTrackColor,
  });

  /// Keeps existing native adaptive switches on mobile and uses the shared
  /// desktop switch when the same screen is opened on Windows.
  static Widget adaptive({
    Key? key,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => isWindowsDesktop
      ? MusicSwitch(key: key, value: value, onChanged: onChanged)
      : Switch.adaptive(key: key, value: value, onChanged: onChanged);

  // A build flavor is fixed for the process; no runtime state swapping.
  @override
  State<CupertinoSwitch> createState() =>
      DistributionChannel.isBeta ? _MusicSwitchState() : super.createState();
}

class _MusicSwitchState extends State<CupertinoSwitch> {
  @override
  Widget build(BuildContext context) {
    if (isWindowsDesktop) {
      return DesktopMusicSwitch(
        value: widget.value,
        onChanged: widget.onChanged,
        activeColor:
            widget.activeTrackColor ??
            CupertinoDynamicColor.resolve(CupertinoColors.systemGreen, context),
      );
    }
    return Semantics(
      enabled: widget.onChanged != null,
      child: IgnorePointer(
        ignoring: widget.onChanged == null,
        child: ExcludeFocus(
          excluding: widget.onChanged == null,
          child: GlassSwitch(
            value: widget.value,
            activeColor: widget.activeTrackColor,
            onChanged: (value) => widget.onChanged?.call(value),
          ),
        ),
      ),
    );
  }
}
