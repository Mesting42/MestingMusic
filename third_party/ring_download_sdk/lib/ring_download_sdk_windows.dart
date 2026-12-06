import 'src/sdk/network.dart';

/// Flutter's Windows registration entry. Native RTC and filesystem plugins
/// remain their respective owners; this SDK adds no Android channel handler.
class RingDownloadSdkWindows {
  static void registerWith() => RingNetwork.registerWindows();
}
