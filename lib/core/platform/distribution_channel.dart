import 'package:flutter/services.dart' show appFlavor;

import 'windows_desktop.dart';

/// The public Android v1.1.86 APK uses the internal beta presentation. Desktop
/// follows that release's UI and product behavior, with its own update feed.
class DistributionChannel {
  DistributionChannel._();

  static bool get isBeta => isWindowsDesktop || appFlavor == 'beta';

  // Installation identity is independent of the internal native/UI flavor.
  // Keep the established update feed; changing the package does not authorize
  // publishing or switching the application to the old stable implementation.
  static String get packageName =>
      isWindowsDesktop ? 'com.mesting.music.windows' : 'com.mesting.music';

  static String get updateManifestUrl {
    // An Android manifest can never update a Windows installation.
    if (isWindowsDesktop) {
      return const String.fromEnvironment('MESTING_WINDOWS_UPDATE_MANIFEST');
    }
    const root =
        'https://mesting-d5gm7tuhxacddccfb-1331507389.tcloudbaseapp.com/releases/android';
    return '$root/${isBeta ? 'beta/' : ''}latest.json';
  }
}
