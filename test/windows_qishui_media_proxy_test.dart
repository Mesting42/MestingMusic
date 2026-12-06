import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/network/system_music_io_client.dart';
import 'package:mesting_music/core/network/windows_music_proxy.dart';

void main() {
  final media = Uri.parse('https://media.example.test/audio');

  test('uses the manual proxy for the matching protocol', () {
    expect(
      windowsManualProxyFor(media, 'proxy.test:8080', ''),
      'PROXY proxy.test:8080',
    );
    expect(
      windowsManualProxyFor(
        media,
        'http=unused.test:80;https=proxy.test:8080',
        '',
      ),
      'PROXY proxy.test:8080',
    );
    expect(windowsManualProxyFor(media, 'http=proxy.test:8080', ''), isNull);
    expect(windowsManualProxyFor(media, 'socks://proxy.test:1080', ''), isNull);
    expect(
      windowsManualProxyFor(media, 'http://private@proxy.test:8080', ''),
      isNull,
    );
  });

  test('honors wildcard, port-specific and local exclusions', () {
    const proxy = 'proxy.test:8080';
    expect(windowsManualProxyFor(media, proxy, '*.example.test'), isNull);
    expect(
      windowsManualProxyFor(media, proxy, 'media.example.test:443'),
      isNull,
    );
    expect(
      windowsManualProxyFor(media, proxy, 'media.example.test:80'),
      'PROXY proxy.test:8080',
    );
    expect(
      windowsManualProxyFor(Uri.https('intranet'), proxy, '<local>'),
      isNull,
    );
  });

  test(
    'never applies the desktop media proxy to the loopback signer',
    () async {
      final policy = MusicSystemNetwork(
        android: false,
        proxyForDesktop: (_) => 'PROXY proxy.test:8080',
      );
      expect((await policy.policy(media)).proxy, 'PROXY proxy.test:8080');
      expect(
        (await policy.policy(Uri.parse('http://127.0.0.1:18899/sign'))).proxy,
        'DIRECT',
      );
    },
  );
}
