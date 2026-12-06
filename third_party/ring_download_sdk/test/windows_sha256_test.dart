import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_file_io.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_windows_hash.dart';

void main() {
  for (final length in [
    0,
    1,
    55,
    56,
    63,
    64,
    65,
    65535,
    65536,
    65537,
    1048576,
    1048607,
  ]) {
    test(
      'Windows SHA256 bytes and file match Dart for $length bytes',
      () async {
        final bytes = Uint8List.fromList(
          List.generate(length, (i) => (i * 131 + 29) & 255),
        );
        final expected = sha256.convert(bytes).toString();
        final directory = await Directory.systemTemp.createTemp('ring-cng-');
        try {
          final file = File('${directory.path}/校验-$length.bin');
          await file.writeAsBytes(bytes, flush: true);
          expect(AppUpgradeWindowsHash.tryBytes(bytes), expected);
          expect(await AppUpgradeWindowsHash.tryFile(file.path), expected);
          expect(await appUpgradeFileSha256(file.path), expected);
          await file.delete();
        } finally {
          await directory.delete(recursive: true);
        }
      },
      skip: !Platform.isWindows,
    );
  }

  test('Windows SHA256 matches the independent abc vector', () {
    expect(
      AppUpgradeWindowsHash.tryBytes(Uint8List.fromList(utf8.encode('abc'))),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  }, skip: !Platform.isWindows);

  test('Windows SHA256 never reuses a digest after file replacement', () async {
    final directory = await Directory.systemTemp.createTemp(
      'ring-cng-replace-',
    );
    try {
      final file = File('${directory.path}/payload');
      await file.writeAsString('abc', flush: true);
      final first = await appUpgradeFileSha256(file.path);
      await file.writeAsString('abd', flush: true);
      final second = await appUpgradeFileSha256(file.path);
      expect(second, sha256.convert(utf8.encode('abd')).toString());
      expect(second, isNot(first));
    } finally {
      await directory.delete(recursive: true);
    }
  }, skip: !Platform.isWindows);

  test(
    'Windows SHA256 missing-file failure does not break the next hash',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'ring-cng-error-',
      );
      try {
        await expectLater(
          AppUpgradeWindowsHash.tryFile('${directory.path}/missing'),
          throwsA(isA<FileSystemException>()),
        );
        final file = File('${directory.path}/present');
        await file.writeAsString('abc');
        expect(
          await AppUpgradeWindowsHash.tryFile(file.path),
          sha256.convert(utf8.encode('abc')).toString(),
        );
      } finally {
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
}
