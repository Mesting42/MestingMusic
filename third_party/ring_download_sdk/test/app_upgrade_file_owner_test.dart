import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_file_owner.dart';

void main() {
  late Directory root;
  late File part, replaced;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('p8p-file-owner-');
    final directory = Directory('${root.path}/app-upgrades');
    part = File('${directory.path}/music-0123456789ab.exe.part');
    replaced = File('${directory.path}/music-aaaaaaaaaaaa.exe.part');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'a second isolate cannot recover an active release after a digest change',
    () async {
      final owner = await AppUpgradeFileOwner.acquire(part);
      final otherPath = replaced.path;
      try {
        expect(owner.owns(replaced), isTrue);
        final result = await Isolate.run(() => _tryOpen(otherPath));
        expect(result, 'download_already_active');
        expect(await part.parent.list().toList(), isEmpty);
      } finally {
        await owner.release();
      }
      expect(owner.owns(replaced), isFalse);
      expect(await _tryOpen(otherPath), 'opened');
      await owner.release();
    },
  );

  test('the nested receiver borrows only its live matching task', () async {
    final token = Object();
    final owner = await AppUpgradeFileOwner.acquire(part);
    mixedDownloadOwners[token] = owner;
    try {
      expect(await withP8PFileOwner(replaced, token, () async => 42), 42);
      await expectLater(
        withP8PFileOwner(part, Object(), () async => 0),
        throwsA(isA<StateError>()),
      );
    } finally {
      await owner.release();
    }
    final next = await AppUpgradeFileOwner.acquire(part);
    try {
      await expectLater(
        withP8PFileOwner(part, token, () async => 0),
        throwsA(isA<StateError>()),
      );
    } finally {
      await next.release();
    }
  });
}

Future<String> _tryOpen(String path) async {
  try {
    final owner = await AppUpgradeFileOwner.acquire(File(path));
    await owner.release();
    return 'opened';
  } on StateError catch (error) {
    return error.message;
  }
}
