import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:jni/jni.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_android_piece_hash.dart';

// Run on a desktop JVM with the directory containing the dartjni library.
// Use fixed vectors so a silent change to the hashing backend cannot regenerate
// the expected answers.
void main(List<String> args) {
  if (args.length != 1) {
    throw ArgumentError(
      'Expected the directory containing the dartjni library',
    );
  }
  // Windows' DLL search can exclude PATH when dartjni loads its dependency.
  final javaHome = Platform.environment['JAVA_HOME'];
  if (Platform.isWindows && javaHome != null) {
    DynamicLibrary.open('$javaHome/bin/server/jvm.dll');
  }
  Jni.setDylibDir(dylibDir: args.single);
  try {
    AppUpgradeAndroidPieceHash.digest(Uint8List(1));
    throw StateError(
      'A missing JVM must report that the digest is unavailable',
    );
  } on NoJvmInstanceError {
    // The SDK can now choose its Dart SHA backend without losing a piece.
  }
  final storeHash = AppUpgradeAndroidPieceHash();
  final abc = Uint8List.fromList(ascii.encode('abc'));
  if (storeHash.tryDigest(abc) != null) {
    throw StateError('Expected the store to fall back while the JVM is absent');
  }
  Jni.spawn(dylibDir: args.single);

  const abcSha =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
  const fullSha =
      'fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83';
  const tailSha =
      '2fe741af801cc238602ac0ec6a7b0c3a8a87c7fc7d7f02a3fe03d1c12eac4d8f';
  const damagedSha =
      'c74511c27ed1dd148bbffd5299d55c0788ee5556d5cb7bc20fdd1262cb1dde3b';

  // Guard bytes must be excluded at both ends, including on a read-only view.
  const pieceLength = 1024 * 1024;
  final allocation = Uint8List(pieceLength + 2)
    ..fillRange(0, pieceLength + 2, 0xa5);
  final piece = Uint8List.sublistView(allocation, 1, pieceLength + 1);
  for (var i = 0; i < piece.length; i++) {
    piece[i] = i & 0xff;
  }

  if (storeHash.tryDigest(abc) != null ||
      AppUpgradeAndroidPieceHash().tryDigest(abc) != abcSha) {
    throw StateError('A provider failure must be scoped to the original store');
  }
  check('abc', abc, abcSha);
  check('full piece with nonzero offset', piece.asUnmodifiableView(), fullSha);
  check('57-byte tail', Uint8List.sublistView(piece, 0, 57), tailSha);
  piece.last ^= 0x80;
  check('one damaged byte', piece, damagedSha);
  piece.last ^= 0x80;
  check('restored full piece', piece, fullSha);
  check('abc after full piece', abc, abcSha);
  stdout.writeln(
    'Passed missing-JVM and per-store fallback checks and 6 JVM SHA-256 vectors.',
  );
}

void check(String name, Uint8List input, String expected) {
  final actual = AppUpgradeAndroidPieceHash.digest(input);
  if (actual != expected) {
    throw StateError('$name expected $expected, received $actual');
  }
}
