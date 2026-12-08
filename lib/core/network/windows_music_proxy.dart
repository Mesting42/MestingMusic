import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class _WindowsUserProxyConfig extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Utf16> autoConfigUrl;
  external Pointer<Utf16> proxy;
  external Pointer<Utf16> bypass;
}

final _readUserProxy = DynamicLibrary.open('winhttp.dll')
    .lookupFunction<
      Int32 Function(Pointer<_WindowsUserProxyConfig>),
      int Function(Pointer<_WindowsUserProxyConfig>)
    >('WinHttpGetIEProxyConfigForCurrentUser');
final _freeUserProxyString = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('GlobalFree');

/// Reads the active Windows connection's manual HTTP proxy.
/// PAC evaluation and proxy credentials are outside this Dart transport.
String? windowsMusicProxyFor(Uri uri) {
  if (!Platform.isWindows) return null;
  final config = calloc<_WindowsUserProxyConfig>();
  try {
    if (_readUserProxy(config) == 0 || config.ref.proxy == nullptr) return null;
    return windowsManualProxyFor(
      uri,
      config.ref.proxy.toDartString(),
      config.ref.bypass == nullptr ? '' : config.ref.bypass.toDartString(),
    );
  } finally {
    for (final value in [
      config.ref.proxy,
      config.ref.bypass,
      config.ref.autoConfigUrl,
    ]) {
      if (value != nullptr) _freeUserProxyString(value.cast());
    }
    calloc.free(config);
  }
}

/// Kugou's API and WebSocket use the same configured Windows network route.
String? windowsKugouProxyFor(Uri uri) {
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) return null;
  final host = uri.host;
  final api =
      uri.port == 443 && (host == 'kugou.com' || host.endsWith('.kugou.com'));
  final messages = host == 'online.kugou.com' && uri.port == 1029;
  return api || messages ? windowsMusicProxyFor(uri) : null;
}

String? windowsManualProxyFor(Uri uri, String configured, String bypass) {
  final host = uri.host.toLowerCase();
  for (final entry in bypass.toLowerCase().split(RegExp(r'[;\s]+'))) {
    if (entry.isEmpty) continue;
    if (entry == '<local>' && !host.contains('.') && !host.contains(':')) {
      return null;
    }
    final pattern = entry.split('*').map(RegExp.escape).join('.*');
    final match = RegExp('^$pattern\$');
    if (match.hasMatch(host) || match.hasMatch('$host:${uri.port}')) {
      return null;
    }
  }

  String? generalProxy;
  String? schemeProxy;
  for (final entry in configured.split(';')) {
    final separator = entry.indexOf('=');
    if (separator < 0) {
      if (entry.trim().isNotEmpty) generalProxy ??= entry.trim();
    } else if (entry.substring(0, separator).trim().toLowerCase() ==
        uri.scheme) {
      schemeProxy = entry.substring(separator + 1).trim();
    }
  }
  final selected = schemeProxy ?? generalProxy;
  if (selected == null || selected.isEmpty) return null;
  final proxy = Uri.tryParse(
    selected.contains('://') ? selected : 'http://$selected',
  );
  if (proxy == null ||
      proxy.scheme != 'http' ||
      proxy.host.isEmpty ||
      proxy.userInfo.isNotEmpty ||
      (proxy.path.isNotEmpty && proxy.path != '/') ||
      proxy.hasQuery ||
      proxy.hasFragment ||
      proxy.port < 1 ||
      proxy.port > 65535) {
    return null;
  }
  final proxyHost = proxy.host.contains(':') ? '[${proxy.host}]' : proxy.host;
  return 'PROXY $proxyHost:${proxy.port}';
}
