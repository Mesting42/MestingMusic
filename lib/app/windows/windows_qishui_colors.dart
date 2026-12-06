import 'package:flutter/material.dart';

/// The Windows sidebar and playback dock share the same Soda accent, with
/// separate colors for the glass backgrounds in each brightness mode.
({Color selectionBackground, Color accent}) qishuiWindowsColors(
  Brightness brightness,
) => switch (brightness) {
  Brightness.dark => (
    selectionBackground: const Color(0xFF103C29),
    accent: const Color(0xFF75EEA0),
  ),
  Brightness.light => (
    selectionBackground: const Color(0xFFD8F2E3),
    accent: const Color(0xFF18653D),
  ),
};
