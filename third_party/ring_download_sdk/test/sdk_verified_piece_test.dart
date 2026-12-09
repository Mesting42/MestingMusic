import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/compat.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_p2p_piece_store.dart'
    show ReceivedPieceBuffer;

void main() {
  late Directory directory;
  late Uint8List payload;
  late AppUpgradeP2PManifest manifest;
  late AppUpgradeP2PPieceStore store;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sdk-owned-piece-');
    payload = Uint8List.fromList(List.generate(1024, (index) => index % 251));
    manifest = AppUpgradeP2PManifest(
      fileSize: payload.length,
      sha256: sha256.convert(payload).toString(),
      pieceHashes: [sha256.convert(payload).toString()],
      stunUrls: const ['stun:example.test:3479'],
      apiBase: 'https://download1.csnas.asia/api/app/lifering/p2p',
      serverSeedUrl:
          'https://download1.csnas.asia/api/app/lifering/p2p/server-offer',
    );
    store = AppUpgradeP2PPieceStore(
      File('${directory.path}/result.apk'),
      manifest,
    );
  });
  tearDown(() async {
    await store.close();
    await directory.delete(recursive: true);
  });

  test(
    'receiver to writer hashes once and final file still gets full SHA',
    () async {
      final receiver = AppUpgradeP2PPieceReceiver(store, 0);
      receiver.start({'index': 0, 'size': payload.length});
      receiver.add(payload);
      final verified = receiver.end({'index': 0});
      await store.append(0, 0, verified);
      expect(store.metrics['piece_verify_calls'], 1);
      expect(store.metrics['piece_verify_reused'], 1);
      expect(await store.completeAndVerified(), true);
      expect(store.metrics['full_sha_scans'], 1);
    },
  );

  test('caller mutation cannot alter verified owned bytes', () async {
    final expected = Uint8List.fromList(payload);
    final verified = store.verifyOwnedPiece(0, payload);
    payload[0] ^= 255;
    await store.append(0, 0, verified);
    expect(await store.file.readAsBytes(), expected);
    expect(await store.completeAndVerified(), true);
  });

  test('Windows buffered writer scopes SHA reuse to the open file', () async {
    store = AppUpgradeP2PPieceStore(store.file, manifest, bufferedWrites: true);
    await store.append(0, 0, payload);
    expect(store.validPiece(0, payload), isTrue);
    payload[0] ^= 255;
    expect(store.validPiece(0, payload), isFalse);
    expect(store.metrics['piece_windows_reusable_sha_calls'], 2);
    await store.close();
    payload[0] ^= 255;
    expect(store.validPiece(0, payload), isTrue);
    expect(store.metrics['piece_windows_reusable_sha_calls'], 2);
    expect(await store.completeAndVerified(), isTrue);
  }, skip: !Platform.isWindows);

  test(
    'a complete HTTP range keeps one immutable payload through write',
    () async {
      final input = Uint8List.fromList(payload);
      final buffer = ReceivedPieceBuffer(input.length)
        ..add(Uint8List.sublistView(input, 0, 7))
        ..add(Uint8List.sublistView(input, 7));
      final range = buffer.finishHttpRange();
      input[0] ^= 255;
      expect(buffer.finishHttpRange, throwsStateError);
      expect(() => buffer.add(Uint8List(1)), throwsStateError);
      expect(() => range.buffer.asUint8List()[0] = 9, throwsUnsupportedError);
      expect(store.verifyOwnedPiece(0, range), same(range));
      await store.append(0, 0, range);
      expect(store.metrics['piece_verify_calls'], 1);
      expect(store.metrics['https_copy_avoided_bytes'], payload.length);
      expect(await store.completeAndVerified(), true);
    },
  );

  test(
    'frozen HTTP ranges still require a full piece and its manifest SHA',
    () {
      final short = ReceivedPieceBuffer(payload.length)..add(Uint8List(1));
      expect(short.finishHttpRange, throwsStateError);
      final bad = ReceivedPieceBuffer(payload.length)
        ..add(Uint8List(payload.length));
      expect(
        () => store.verifyOwnedPiece(0, bad.finishHttpRange()),
        throwsA(isA<AppUpgradeP2PFailure>()),
      );
      expect(store.metrics['https_copy_avoided_bytes'], isNull);
    },
  );

  test('parallel cache reads freeze the full piece and the short tail', () async {
    const chunk = AppUpgradeP2PManifest.chunkSize;
    final full = Uint8List(chunk + payload.length)
      ..fillRange(0, chunk, 37)
      ..setRange(chunk, chunk + payload.length, payload);
    final cache = File('${directory.path}/bootstrap');
    await cache.writeAsBytes(full);
    store = AppUpgradeP2PPieceStore(
      store.file,
      AppUpgradeP2PManifest(
        fileSize: full.length,
        sha256: sha256.convert(full).toString(),
        pieceHashes: [
          sha256.convert(Uint8List.sublistView(full, 0, chunk)).toString(),
          manifest.pieceHashes.single,
        ],
        stunUrls: manifest.stunUrls,
        apiBase: manifest.apiBase,
        serverSeedUrl: manifest.serverSeedUrl,
      ),
    );

    final ranges = await Future.wait([
      ReceivedPieceBuffer.readFileRange(cache.path, chunk, payload.length),
      ReceivedPieceBuffer.readFileRange(cache.path, 0, chunk),
    ]);
    final tail = ranges.first!;
    final head = ranges.last!;
    await cache.delete();
    expect(() => tail.buffer.asUint8List()[0] = 1, throwsUnsupportedError);
    expect(store.verifyOwnedPiece(1, tail), same(tail));
    expect(store.verifyOwnedPiece(0, head), same(head));
    await store.append(0, 0, head);
    await store.append(chunk, 1, tail);
    expect(store.metrics['piece_verify_calls'], 2);
    expect(await store.completeAndVerified(), isTrue);
  });

  test('an incomplete or missing cache range is unavailable', () async {
    final cache = File('${directory.path}/bootstrap');
    await cache.writeAsBytes(payload);
    expect(
      await ReceivedPieceBuffer.readFileRange(cache.path, 1, payload.length),
      isNull,
    );
    await cache.delete();
    expect(
      await ReceivedPieceBuffer.readFileRange(cache.path, 0, payload.length),
      isNull,
    );
    expect(await store.file.exists(), isFalse);
  });

  test('a complete cache read still requires the manifest piece SHA', () async {
    final cache = File('${directory.path}/bootstrap');
    final corrupt = Uint8List.fromList(payload)..[0] ^= 255;
    await cache.writeAsBytes(corrupt);
    final range = await ReceivedPieceBuffer.readFileRange(
      cache.path, 0, payload.length,
    );
    expect(range, isNotNull);
    expect(
      () => store.verifyOwnedPiece(0, range!),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    expect(store.metrics['piece_verify_calls'], 1);
    expect(await store.file.exists(), isFalse);
  });

  for (final readSize in [1024, 73]) {
    test('overridden $readSize-byte reads cannot mutate verified data', () async {
      final alias = Uint8List.fromList(payload);
      final handle = _AliasedCacheHandle(alias, readSize);
      final range = await IOOverrides.runZoned(
        () => ReceivedPieceBuffer.readFileRange('bootstrap', 0, payload.length),
        createFile: (_) => _AliasedCacheFile(handle),
      );
      expect(handle.closed, isTrue);
      final verified = store.verifyOwnedPiece(0, range!);
      alias.fillRange(0, alias.length, 0);
      await store.append(0, 0, verified);
      expect(await store.file.readAsBytes(), payload);
      expect(await store.completeAndVerified(), isTrue);
    });
  }

  test(
    'a caller-owned read-only view still gets a defensive snapshot',
    () async {
      final verified = store.verifyOwnedPiece(0, payload.asUnmodifiableView());
      payload[0] ^= 255;
      await store.append(0, 0, verified);
      expect(store.metrics['https_copy_avoided_bytes'], isNull);
      expect(await store.completeAndVerified(), true);
    },
  );

  test('typed list buffer and byte-data mutation paths stay read only', () {
    final verified = store.verifyOwnedPiece(0, payload);
    expect(() => verified[0] = 9, throwsUnsupportedError);
    expect(() => verified.buffer.asUint8List()[0] = 9, throwsUnsupportedError);
    expect(
      () => verified.buffer.asByteData().setUint8(0, 9),
      throwsUnsupportedError,
    );
    expect(
      () => Uint8List.sublistView(verified)[0] = 9,
      throwsUnsupportedError,
    );
  });

  test(
    'untrusted append snapshots bytes before asynchronous file work',
    () async {
      final expected = Uint8List.fromList(payload);
      final writing = store.append(0, 0, payload);
      payload[0] ^= 255;
      await writing;
      expect(await store.file.readAsBytes(), expected);
      expect(await store.completeAndVerified(), true);
    },
  );

  test('payload from another store is independently verified', () async {
    final verified = store.verifyOwnedPiece(0, payload);
    final other = AppUpgradeP2PPieceStore(
      File('${directory.path}/other.apk'),
      manifest,
    );
    await other.append(0, 0, verified);
    expect(other.metrics['piece_verify_calls'], 1);
    await other.close();
  });

  test('changed manifest hashes cannot reuse an old receipt', () async {
    final verified = store.verifyOwnedPiece(0, payload);
    manifest.pieceHashes[0] = '0' * 64;
    await expectLater(
      store.append(0, 0, verified),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    expect(store.file.existsSync(), false);
  });

  test(
    'disk changes are found by the retained whole-file verification',
    () async {
      await store.append(0, 0, store.verifyOwnedPiece(0, payload));
      final changed = Uint8List.fromList(payload)..[0] ^= 255;
      await store.file.writeAsBytes(changed);
      expect(await store.completeAndVerified(), false);
    },
  );

  test('corrupt and truncated untrusted pieces are never written', () async {
    final changed = Uint8List.fromList(payload)..[0] ^= 255;
    await expectLater(
      store.append(0, 0, changed),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    await expectLater(
      store.append(0, 0, Uint8List(1)),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    expect(store.file.existsSync(), false);
  });
}

class _AliasedCacheFile implements File {
  _AliasedCacheFile(this.handle);
  final RandomAccessFile handle;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async => handle;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AliasedCacheHandle implements RandomAccessFile {
  _AliasedCacheHandle(this.bytes, this.readSize);
  final Uint8List bytes;
  final int readSize;
  int cursor = 0;
  bool closed = false;

  @override
  Future<Uint8List> read(int count) async {
    final start = cursor;
    cursor += count.clamp(0, readSize).clamp(0, bytes.length - start);
    return Uint8List.sublistView(bytes, start, cursor);
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
