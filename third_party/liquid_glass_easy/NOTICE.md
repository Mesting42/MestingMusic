Liquid Glass Easy 5.2.0
https://github.com/AhmeedGamil/liquid_glass_easy
MIT License. Upstream commit ba732aa38927a05c2a8604f843fa4bb54b87fb14.
Optical shaders and the spring integrator retain upstream bytes.
Mesting 1.1.22 adds src/haptics.dart and its public export. The tab, switch and
slider forward their original feedback sites to that injectable policy so the
application's existing preference can disable and coalesce feedback. The default
policy retains the upstream platform calls. No optical algorithm was modified.
The Mesting visual adapter remains in the legacy controls package.

The Morph Lite fallback preserves the host contentBlur budget instead of resetting
it to the preset default. Its native single-lens physics remain unchanged.

The Windows playback dock opts into a cropped Skia capture on application
frames, independent of the other controls' Lite default. It samples only the
viewport strip behind the lens and schedules no frames while idle.

The Windows switches opt into full Skia refraction only for
their small track capture and commit a drag's value on release. The visual
reference is Kyant0/AndroidLiquidGlass's LiquidToggle example. The Flutter
implementation uses the vendored Liquid Glass Easy component.
https://github.com/Kyant0/AndroidLiquidGlass/blob/65ab177e90e5c1d8c62e70cf7755841982da65f6/app/src/commonMain/kotlin/com/kyant/backdrop/catalog/components/LiquidToggle.kt
