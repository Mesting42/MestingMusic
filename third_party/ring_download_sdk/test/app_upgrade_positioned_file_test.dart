import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_p2p_protocol.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_positioned_file.dart';

void main() {
  const chunk = AppUpgradeP2PManifest.chunkSize;
  final first = Uint8List(chunk)..fillRange(0, chunk, 7);
  final second = Uint8List(chunk)..fillRange(0, chunk, 23);
  final last = Uint8List.fromList([1, 2, 3]);
  final bytes =
      (BytesBuilder()
            ..add(first)
            ..add(second)
            ..add(last))
          .takeBytes();
  final digest = sha256.convert(bytes).toString();
  final manifest = AppUpgradeP2PManifest(
    fileSize: bytes.length,
    sha256: digest,
    pieceHashes: [
      for (final piece in [first, second, last])
        sha256.convert(piece).toString(),
    ],
    stunUrls: const [],
    apiBase: '',
    serverSeedUrl: '',
  );
  late Directory directory;
  late File part, work, record;
  late AppUpgradePositionedFile positioned;

  Future<void> recover() =>
      AppUpgradePositionedFile.recover(part, bytes.length, digest);

  Future<void> writeAt(File file, int offset, Uint8List data) async {
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.setPosition(offset);
      await handle.writeFrom(data);
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  void expectClean() {
    expect(work.existsSync(), isFalse);
    expect(record.existsSync(), isFalse);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('p8p-positioned-');
    part = File('${directory.path}/download.part');
    work = File('${part.path}.p8p-work');
    record = File('${part.path}.p8p-pieces');
    positioned = AppUpgradePositionedFile(part, manifest);
  });

  tearDown(() => directory.delete(recursive: true));

  test('normal handoff exposes only the retained contiguous prefix', () async {
    await part.writeAsBytes(first);
    expect(positioned.current.path, part.path);
    final active = await positioned.begin(chunk);
    expect(positioned.current.path, active.path);
    await writeAt(active, chunk * 2, last);
    expect(await active.length(), bytes.length);
    expect(part.existsSync(), isFalse);
    await positioned.finish(chunk);
    expect(positioned.current.path, part.path);
    expect(await part.length(), chunk);
    expect(
      sha256.convert(await part.readAsBytes()).toString(),
      sha256.convert(first).toString(),
    );
    expectClean();
  });

  test('filling a gap in place preserves the short final piece', () async {
    final active = await positioned.begin(0);
    await writeAt(active, chunk * 2, last);
    await writeAt(active, 0, first);
    await writeAt(active, chunk, second);
    await positioned.finish(bytes.length);
    expect(sha256.convert(await part.readAsBytes()).toString(), digest);
    expectClean();
  });

  test(
    'changed prefix and stale private paths are never overwritten',
    () async {
      await part.writeAsBytes(first);
      await expectLater(
        positioned.begin(0),
        throwsA(isA<AppUpgradeP2PFailure>()),
      );
      expectClean();
      await work.writeAsString('existing work');
      await expectLater(
        positioned.begin(chunk),
        throwsA(isA<FileSystemException>()),
      );
      expect(await work.readAsString(), 'existing work');
      expect(record.existsSync(), isFalse);
      await work.delete();
      await record.writeAsString('existing record');
      await expectLater(
        positioned.begin(chunk),
        throwsA(isA<FileSystemException>()),
      );
      expect(await record.readAsString(), 'existing record');
      expect(await part.length(), chunk);
    },
  );

  test('a short file cannot be padded into a valid prefix', () async {
    await positioned.begin(0);
    await expectLater(
      positioned.finish(chunk),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    expect(part.existsSync(), isFalse);
    await recover();
    expect(await part.length(), 0);
    expectClean();
  });

  test('finish and restart respect an independently returned part', () async {
    final active = await positioned.begin(0);
    await writeAt(active, 0, first);
    await part.writeAsString('new HTTPS prefix');
    await expectLater(
      positioned.finish(chunk),
      throwsA(isA<FileSystemException>()),
    );
    await recover();
    expect(await part.readAsString(), 'new HTTPS prefix');
    expectClean();
  });

  test('crash with a full-length hole recovers up to the first gap', () async {
    final active = await positioned.begin(0);
    await writeAt(active, 0, first);
    await writeAt(active, chunk * 2, last);
    await recover();
    await recover();
    expect(await part.length(), chunk);
    expect(
      sha256.convert(await part.readAsBytes()).toString(),
      sha256.convert(first).toString(),
    );
    expectClean();
  });

  test('recovery rechecks even the prefix that existed before begin', () async {
    await part.writeAsBytes(first);
    final active = await positioned.begin(chunk);
    await writeAt(active, 0, second);
    await recover();
    expect(await part.length(), 0);
    expectClean();
  });

  test(
    'crash keeps a complete short last piece but drops a torn one',
    () async {
      final active = await positioned.begin(0);
      await active.writeAsBytes(bytes);
      await recover();
      expect(sha256.convert(await part.readAsBytes()).toString(), digest);
      expectClean();
      final next = AppUpgradePositionedFile(part, manifest);
      final reopened = await next.begin(bytes.length);
      await reopened.writeAsBytes(
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
      );
      await recover();
      expect(await part.length(), chunk * 2);
      expectClean();
    },
  );

  for (final fault in ['missing', 'torn', 'checksum', 'identity', 'size']) {
    test('crash discards work with $fault manifest information', () async {
      final active = await positioned.begin(0);
      await writeAt(active, 0, first);
      if (fault == 'missing') await record.delete();
      if (fault == 'torn') await record.writeAsString('torn');
      if (fault == 'checksum') {
        final data = await record.readAsBytes();
        data.last = data.last == 48 ? 49 : 48;
        await record.writeAsBytes(data);
      }
      await AppUpgradePositionedFile.recover(
        part,
        bytes.length + (fault == 'size' ? 1 : 0),
        fault == 'identity' ? sha256.convert(first).toString() : digest,
      );
      expect(part.existsSync(), isFalse);
      expectClean();
    });
  }

  test('discard only removes the exact private paths for this task', () async {
    final other = File('${part.path}.https-bootstrap');
    await part.writeAsString('ordinary');
    await other.writeAsString('bootstrap');
    await record.writeAsString('crash before move');
    await recover();
    expectClean();
    await work.create();
    await record.create();
    await AppUpgradePositionedFile.discard(part);
    await AppUpgradePositionedFile.discard(part);
    expectClean();
    expect(await part.readAsString(), 'ordinary');
    expect(await other.readAsString(), 'bootstrap');
  });
}
