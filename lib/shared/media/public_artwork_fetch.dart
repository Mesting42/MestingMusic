import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Windows can lose the primary NetEase CDN while the same public image is
/// still available on another NetEase shard. Keep the original path and query,
/// and restrict the retry to immutable, unsigned public artwork.
Future<http.Response> fetchPublicArtwork(
  http.Client client,
  Uri uri, {
  required Map<String, String>? headers,
  required Duration timeout,
  required bool neteaseFallback,
}) async {
  if (!neteaseFallback ||
      timeout < const Duration(seconds: 3) ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      (uri.hasPort && uri.port != 443) ||
      !const {
        'p1.music.126.net',
        'p2.music.126.net',
        'p3.music.126.net',
        'p4.music.126.net',
      }.contains(uri.host) ||
      !RegExp(
        r'^/[A-Za-z0-9_=-]+/[0-9]+\.(?:jpg|jpeg|png|webp)$',
        caseSensitive: false,
      ).hasMatch(uri.path) ||
      uri.queryParametersAll.entries.any(
        (entry) =>
            entry.key != 'param' ||
            entry.value.length != 1 ||
            !RegExp(r'^\d+y\d+$').hasMatch(entry.value.single),
      )) {
    return client.get(uri, headers: headers).timeout(timeout);
  }

  final remaining = Stopwatch()..start();
  final firstBudget = timeout ~/ 3;
  http.Response? original;
  try {
    original = await _get(client, uri, headers, firstBudget);
    if (original.statusCode < 400 ||
        (original.statusCode != 403 &&
            original.statusCode != 404 &&
            original.statusCode < 500)) {
      return original;
    }
  } on Object catch (error) {
    if (error is! http.ClientException &&
        error is! IOException &&
        error is! TimeoutException) {
      rethrow;
    }
  }

  try {
    final mirror = uri.replace(host: 'p5.music.126.net');
    final response = await _get(
      client,
      mirror,
      headers,
      timeout - remaining.elapsed,
    );
    if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
      return response;
    }
    return original ?? response;
  } on Object {
    if (original != null) return original;
    rethrow;
  }
}

Future<http.Response> _get(
  http.Client client,
  Uri uri,
  Map<String, String>? headers,
  Duration timeout,
) {
  final abort = Completer<void>();
  final request = http.AbortableRequest('GET', uri, abortTrigger: abort.future);
  if (headers != null) request.headers.addAll(headers);
  return client
      .send(request)
      .then(http.Response.fromStream)
      .timeout(
        timeout,
        onTimeout: () {
          abort.complete();
          throw TimeoutException('Artwork request deadline', timeout);
        },
      );
}
