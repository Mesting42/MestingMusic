import 'dart:io';

/// Platform capabilities, independent of source selection or host eligibility.
/// Android keeps its native resource policy. Windows initially receives only;
/// unknown network cost must never authorize cache advertising or uploads.
class RingPlatformSupport {
  const RingPlatformSupport._(this.p2pReceive, this.cacheSharing);

  final bool p2pReceive;
  final bool cacheSharing;

  static RingPlatformSupport forOperatingSystem(String operatingSystem) =>
      switch (operatingSystem) {
        'android' => const RingPlatformSupport._(true, true),
        'windows' => const RingPlatformSupport._(true, false),
        _ => const RingPlatformSupport._(false, false),
      };

  static RingPlatformSupport get current =>
      forOperatingSystem(Platform.operatingSystem);
}
