import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ring_download_sdk/compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:ring_download_sdk/ring_download_sdk.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_https_bootstrap_progress.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_positioned_file.dart';
import 'package:ring_download_sdk/src/p8p/sources.dart';
import 'package:ring_download_sdk/src/sdk/engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = 'https://download.csnas.asia/lifering/download';
const _backup = 'https://download1.csnas.asia/lifering/download';
const _session = '0123456789abcdef';
const _taskKey = 'app_upgrade.v40.task.recovery';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late AppUpgradeInfo info;
  late Uint8List bytes;
  late Dio http;
  late AppUpgradeServiceEvents events;
  late List<Map> reported;

  AppUpgradeInfo releaseFor(Uint8List payload) => AppUpgradeInfo(
    releaseId: 'recovery',
    versionName: 'test',
    versionCode: 8904,
    releaseNotes: '',
    forceUpdate: false,
    downloadUrl: _source,
    fileSize: payload.length,
    sha256: sha256.convert(payload).toString(),
    downloadSlug: 'lifering',
    downloadEtag: '"release"',
    downloadProtocol: 'APK_SERVICE_V40',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('upgrade-recovery-');
    bytes = Uint8List.fromList(List.generate(64, (index) => index));
    info = releaseFor(bytes);
    http = Dio();
    reported = [];
    final telemetry = Dio();
    telemetry.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          reported.add(Map.from(request.data as Map));
          handler.resolve(Response(requestOptions: request, statusCode: 201));
        },
      ),
    );
    events = AppUpgradeServiceEvents(dio: telemetry);
  });

  tearDown(() async {
    await events.flush();
    http.close(force: true);
    await directory.delete(recursive: true);
  });

  AppUpgradeV40DownloadClient downloader(
    AppUpgradeV40P2PClient p2p, {
    bool httpsHeadStart = false,
  }) => AppUpgradeV40DownloadClient(
    dio: http,
    p2pClient: p2p,
    supportDirectoryLoader: () async => directory,
    serviceEvents: events,
    httpsHeadStart: httpsHeadStart,
  );

  Future<File> download({
    String? backupUrl,
    CancelToken? cancelToken,
    bool httpsHeadStart = false,
    void Function(AppUpgradeP2PDiagnostic)? diagnostic,
  }) =>
      downloader(
        AppUpgradeV40P2PClient(isAndroid: false, diagnostic: diagnostic),
        httpsHeadStart: httpsHeadStart,
      ).download(
        info: info,
        url: _source,
        backupUrl: backupUrl,
        refreshRelease: () async => info,
        onProgress: (_, _) {},
        cancelToken: cancelToken,
      );

  void respond(
    RequestOptions request,
    RequestInterceptorHandler handler,
    int status,
    Stream<Uint8List> body,
    Map<String, List<String>> headers,
  ) {
    handler.resolve(
      Response(
        requestOptions: request,
        statusCode: status,
        headers: Headers.fromMap(headers),
        data: ResponseBody(body, status, headers: headers),
      ),
    );
  }

  test(
    'a second client cannot recover files owned by a live download',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var calls = 0;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            calls++;
            if (!entered.isCompleted) entered.complete();
            await release.future;
            respond(request, handler, 200, Stream.value(bytes), {
              'content-length': ['${bytes.length}'],
              'etag': [info.downloadEtag],
            });
          },
        ),
      );
      final first = download();
      try {
        await entered.future.timeout(const Duration(seconds: 5));
        await expectLater(
          download().timeout(const Duration(seconds: 5)),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'download_already_active',
            ),
          ),
        );
      } finally {
        release.complete();
        await first;
      }
      expect(calls, 1);
      expect(await (await first).readAsBytes(), bytes);
    },
  );

  test(
    'a refreshed digest removes obsolete partial state and starts a verified new package',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final oldSha = 'f' * 64;
      final oldPart = File(
        '${directory.path}/app-upgrades/recovery-${oldSha.substring(0, 12)}.apk.part',
      );
      await oldPart.parent.create(recursive: true);
      await oldPart.writeAsBytes([99, 99, 99]);
      await prefs.setString(
        _taskKey,
        jsonEncode({
          'releaseId': info.releaseId,
          'slug': info.downloadSlug,
          'sha256': oldSha,
          'fileSize': 99,
          'etag': '"old"',
          'sessionId': _session,
        }),
      );
      await prefs.setString('$_taskKey.event_context', 'old-coverage');
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.headers['range'], isNull);
            expect(request.headers['X-Download-Session-Id'], isNull);
            expect(request.headers['if-range'], isNull);
            respond(request, handler, 200, Stream.value(bytes), {
              'content-length': ['${bytes.length}'],
              'etag': [info.downloadEtag],
            });
          },
        ),
      );
      final file = await download();
      expect(await file.readAsBytes(), bytes);
      expect(sha256.convert(await file.readAsBytes()).toString(), info.sha256);
      expect(await oldPart.exists(), isFalse);
      expect(prefs.getString(_taskKey), isNull);
      expect(prefs.getString('$_taskKey.event_context'), isNull);
    },
  );

  test(
    'Windows mixed reads respect the stopped HTTPS prefix on retries',
    () async {
      const chunk = AppUpgradeP2PManifest.chunkSize;
      bytes = Uint8List(chunk + 19)..fillRange(0, chunk, 7);
      info = releaseFor(bytes);
      final prefixWritten = Completer<void>();
      var requests = 0;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests++;
            final body = requests == 1
                ? Uint8List.sublistView(bytes, 0, chunk)
                : bytes;
            respond(request, handler, 200, Stream.value(body), {
              'content-length': ['${bytes.length}'],
              'etag': [info.downloadEtag],
            });
          },
        ),
      );
      final probe = _BootstrapReaderProbe((part, read) async {
        await prefixWritten.future.timeout(const Duration(seconds: 5));
        expect(await read(1), isNull);
        final file = File('${part.path}.https-bootstrap');
        // A sentinel appearing beyond the writer's final length reveals any
        // retry that accidentally probes the file again for an absent piece.
        await file.writeAsBytes(Uint8List(19), mode: FileMode.append);
        expect(await read(0), Uint8List.sublistView(bytes, 0, chunk));
        expect(await read(1), isNull);
        await file.writeAsBytes([7]);
        expect(await read(0), isNull);
        await file.delete();
        expect(await read(0), isNull);
      });
      final result = await downloader(probe, httpsHeadStart: true).download(
        info: info,
        url: _source,
        backupUrl: null,
        refreshRelease: () async => info,
        onProgress: (received, _) {
          if (received >= chunk && !prefixWritten.isCompleted) {
            prefixWritten.complete();
          }
        },
      );
      expect(requests, 2);
      expect(await result.readAsBytes(), bytes);
    },
    skip: !Platform.isWindows,
  );

  for (final (tail, handoff) in [
    (48 * 1024, 'during-piece'),
    (64 * 1024, 'during-piece'),
    (48 * 1024, 'after-piece'),
    (64 * 1024, 'none'),
  ]) {
    test(
      'Windows reports one HTTPS boundary with $tail tail bytes '
      'and handoff=$handoff',
      () async {
        const chunk = AppUpgradeP2PManifest.chunkSize;
        bytes = Uint8List(chunk)..fillRange(chunk - tail, chunk, 37);
        info = releaseFor(bytes);
        final prefixReported = Completer<void>();
        final handoffStarted = Completer<void>();
        final waitingForBody = Completer<void>();
        final offsets = <int>[];
        final idle = handoff == 'after-piece'
            ? StreamController<Uint8List>()
            : null;
        Stream<Uint8List> body() async* {
          yield Uint8List.sublistView(bytes, 0, chunk - tail);
          if (handoff == 'during-piece') await handoffStarted.future;
          yield Uint8List.sublistView(bytes, chunk - tail);
          if (idle != null) {
            waitingForBody.complete();
            yield* idle.stream;
          }
        }

        var requests = 0;
        http.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requests++;
              respond(request, handler, 200, body(), {
                'content-length': ['$chunk'],
                'etag': [info.downloadEtag],
              });
            },
          ),
        );
        final probe = _BootstrapReaderProbe((_, read) async {
          if (handoff == 'none') return;
          final ready = idle != null ? waitingForBody : prefixReported;
          await ready.future.timeout(const Duration(seconds: 5));
          final piece = read(0);
          handoffStarted.complete();
          expect(await piece, bytes);
          expect(offsets, [chunk - tail, chunk]);
        });
        final result = await downloader(probe, httpsHeadStart: true).download(
          info: info,
          url: _source,
          backupUrl: null,
          refreshRelease: () async => info,
          onProgress: (received, _) {
            offsets.add(received);
            if (received == chunk - tail) prefixReported.complete();
          },
        );
        expect(requests, 1);
        expect(offsets, [chunk - tail, chunk]);
        expect(await result.readAsBytes(), bytes);
        await idle?.close();
      },
      skip: !Platform.isWindows,
    );
  }

  for (final httpsHeadStart in [false, true]) {
    test('HTTPS head start $httpsHeadStart resumes at the first hole '
        'after a positioned writer disappears', () async {
      const chunk = AppUpgradeP2PManifest.chunkSize;
      const tail = 19;
      bytes = Uint8List(2 * chunk + tail)
        ..fillRange(0, chunk, 12)
        ..fillRange(chunk, 2 * chunk, 37)
        ..fillRange(2 * chunk, 2 * chunk + tail, 54);
      info = releaseFor(bytes);
      final part = File(
        '${directory.path}/app-upgrades/'
        'recovery-${info.sha256.substring(0, 12)}.apk.part',
      );
      await part.parent.create(recursive: true);
      await part.writeAsBytes(Uint8List.sublistView(bytes, 0, chunk));
      final manifest = AppUpgradeP2PManifest(
        fileSize: bytes.length,
        sha256: info.sha256,
        pieceHashes: [
          for (final piece in [
            Uint8List.sublistView(bytes, 0, chunk),
            Uint8List.sublistView(bytes, chunk, 2 * chunk),
            Uint8List.sublistView(bytes, 2 * chunk),
          ])
            sha256.convert(piece).toString(),
        ],
        stunUrls: const [],
        apiBase: '',
        serverSeedUrl: '',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _taskKey,
        jsonEncode({
          'releaseId': info.releaseId,
          'slug': info.downloadSlug,
          'sha256': info.sha256,
          'fileSize': info.fileSize,
          'etag': info.downloadEtag,
          'sessionId': _session,
          'httpOrigin': Uri.parse(_source).origin,
          'p2pContributed': true,
          'nonServiceContributed': false,
        }),
      );
      final work = await AppUpgradePositionedFile(part, manifest).begin(chunk);
      final handle = await work.open(mode: FileMode.append);
      try {
        await handle.setPosition(2 * chunk);
        await handle.writeFrom(bytes, 2 * chunk);
        await handle.flush();
      } finally {
        await handle.close();
      }
      // The process died before restoring .part, with a genuine hole in the
      // middle even though the working file already has the release length.
      expect(await work.length(), bytes.length);
      expect(await part.exists(), isFalse);
      final ranges = <Object?>[];
      final end = bytes.length - 1;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            ranges.add(request.headers['range']);
            respond(
              request,
              handler,
              206,
              Stream.value(Uint8List.sublistView(bytes, chunk)),
              {
                'content-range': ['bytes $chunk-$end/${bytes.length}'],
                'etag': [info.downloadEtag],
                'x-download-session-id': [_session],
              },
            );
          },
        ),
      );
      final file = await download(httpsHeadStart: httpsHeadStart);
      expect(ranges, ['bytes=$chunk-${httpsHeadStart ? end : ''}']);
      expect(sha256.convert(await file.readAsBytes()).toString(), info.sha256);
      expect(
        await part.parent.list().map((f) => path.normalize(f.path)).toList(),
        [path.normalize(file.path)],
      );
      await events.flush();
      expect(reported, isEmpty);
    });

    test('a corrupt HTTPS ${httpsHeadStart ? 'bootstrap' : 'resume'} '
        'restarts the backup from byte zero', () async {
      final prefixLength = AppUpgradeP2PManifest.chunkSize + 10;
      bytes = Uint8List(prefixLength + 54);
      info = releaseFor(bytes);
      final prefs = await SharedPreferences.getInstance();
      final part = File(
        '${directory.path}/app-upgrades/'
        'recovery-${info.sha256.substring(0, 12)}.apk.part',
      );
      await part.parent.create(recursive: true);
      await part.writeAsBytes(bytes.sublist(0, prefixLength)..[0] = 255);
      await prefs.setString(
        _taskKey,
        jsonEncode({
          'releaseId': info.releaseId,
          'slug': info.downloadSlug,
          'sha256': info.sha256,
          'fileSize': info.fileSize,
          'etag': info.downloadEtag,
          'sessionId': _session,
          'httpOrigin': Uri.parse(_source).origin,
        }),
      );
      final requests = <String>[];
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request.uri.toString());
            if (requests.length == 1) {
              final end = bytes.length - 1;
              expect(
                request.headers['range'],
                'bytes=$prefixLength-${httpsHeadStart ? end : ''}',
              );
              expect(
                request.headers['X-Download-Session-Id'],
                httpsHeadStart ? isNull : _session,
              );
              respond(
                request,
                handler,
                206,
                Stream.value(bytes.sublist(prefixLength)),
                {
                  'content-range': ['bytes $prefixLength-$end/${bytes.length}'],
                  'etag': [info.downloadEtag],
                  'x-download-session-id': [_session],
                },
              );
            } else {
              expect(request.headers['range'], isNull);
              expect(request.headers['if-range'], isNull);
              expect(request.headers['X-Download-Session-Id'], isNull);
              expect(part.existsSync(), isFalse);
              respond(request, handler, 200, Stream.value(bytes), {
                'content-length': ['${bytes.length}'],
                'etag': [info.downloadEtag],
              });
            }
          },
        ),
      );

      final file = await download(
        backupUrl: _backup,
        httpsHeadStart: httpsHeadStart,
      );
      expect(requests, [_source, _backup]);
      expect(sha256.convert(await file.readAsBytes()).toString(), info.sha256);
      expect(await part.exists(), isFalse);
      expect(prefs.getString(_taskKey), isNull);
    });
  }

  test(
    'two bad HTTPS bodies never publish an APK or retry endlessly',
    () async {
      final requests = <String>[];
      final corrupt = Uint8List.fromList(bytes)..[0] = 255;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request.uri.toString());
            expect(request.headers['range'], isNull);
            respond(request, handler, 200, Stream.value(corrupt), {
              'content-length': ['${corrupt.length}'],
              'etag': [info.downloadEtag],
            });
          },
        ),
      );

      const config = RingDownloadConfig(
        appId: 'lifering',
        observeLifecycle: false,
      );
      final p2p = AppUpgradeV40P2PClient(isAndroid: false);
      final sdk = RingDownloadSdk.withEngine(
        config,
        DefaultRingTransferEngine.forTesting(
          config,
          http: http,
          signal: Dio(),
          p2p: p2p,
          downloadClient: downloader(p2p),
        ),
      );
      addTearDown(sdk.dispose);
      final task = sdk.download(
        RingDownloadRequest(
          releaseId: info.releaseId,
          version: info.versionName,
          url: Uri.parse(_source),
          backupUrl: Uri.parse(_backup),
          fileSize: info.fileSize,
          sha256: info.sha256,
          etag: info.downloadEtag,
        ),
      );
      await expectLater(
        task.completed,
        throwsA(
          isA<RingDownloadException>().having(
            (error) => error.code,
            'code',
            RingDownloadError.integrity,
          ),
        ),
      );
      expect(task.latest.state, RingDownloadState.failed);
      expect(requests, [_source, _backup]);
      expect(
        await Directory('${directory.path}/app-upgrades').list().toList(),
        isEmpty,
      );
      expect(
        (await SharedPreferences.getInstance()).getString(_taskKey),
        isNull,
      );
    },
  );

  test(
    'a backup transport error can still recover from the configured primary',
    () async {
      final requests = <String>[];
      final corrupt = Uint8List.fromList(bytes)..[0] = 255;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final source = request.uri.toString();
            requests.add(source);
            expect(request.headers['range'], isNull);
            if (source == _backup) {
              respond(request, handler, 503, const Stream.empty(), {});
              return;
            }
            respond(
              request,
              handler,
              200,
              Stream.value(requests.length == 1 ? corrupt : bytes),
              {
                'etag': [info.downloadEtag],
              },
            );
          },
        ),
      );

      expect(await (await download(backupUrl: _backup)).readAsBytes(), bytes);
      expect(requests, [_source, _backup, _source]);
    },
  );

  test('integrity recovery still respects an HTTPS quota rejection', () async {
    final requests = <String>[];
    final corrupt = Uint8List.fromList(bytes)..[0] = 255;
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests.add(request.uri.toString());
          if (requests.length == 1) {
            respond(request, handler, 200, Stream.value(corrupt), {
              'etag': [info.downloadEtag],
            });
          } else {
            respond(
              request,
              handler,
              429,
              Stream.value(
                Uint8List.fromList(
                  utf8.encode('{"error":"download_quota_exceeded"}'),
                ),
              ),
              {
                'retry-after': ['3'],
                'x-ratelimit-reason': ['ip-window'],
              },
            );
          }
        },
      ),
    );
    await expectLater(
      download(backupUrl: _backup),
      throwsA(
        isA<AppUpgradeV40RateLimitException>().having(
          (error) => error.retryAfterSeconds,
          'retryAfterSeconds',
          3,
        ),
      ),
    );
    expect(requests, [_source, _backup]);
  });

  test(
    'the last normal attempt still gets one clean integrity retry',
    () async {
      var requests = 0;
      final corrupt = Uint8List.fromList(bytes)..[0] = 255;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests++;
            expect(request.uri.toString(), _source);
            expect(request.headers['range'], isNull);
            if (requests <= 2) {
              respond(request, handler, 503, const Stream.empty(), {});
              return;
            }
            respond(
              request,
              handler,
              200,
              Stream.value(requests == 3 ? corrupt : bytes),
              {
                'content-length': ['${bytes.length}'],
                'etag': [info.downloadEtag],
              },
            );
          },
        ),
      );

      expect(await (await download()).readAsBytes(), bytes);
      expect(requests, 4);
    },
  );

  test(
    'a clean retry on the final attempt follows safe redirects to its body',
    () async {
      for (final target in [
        'https://download1.csnas.asia/lifering/download?repair=1',
        'https://cdn.example.test/recovery.apk?signature=fixture',
      ]) {
        var mainRequests = 0, backupRequests = 0, repairedRequests = 0;
        final corrupt = Uint8List.fromList(bytes)..[0] = 255;
        http.interceptors.clear();
        http.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final source = request.uri.toString();
              if (source == _source) {
                mainRequests++;
                if (mainRequests <= 2) {
                  respond(request, handler, 503, const Stream.empty(), {});
                } else {
                  respond(request, handler, 200, Stream.value(corrupt), {
                    'etag': [info.downloadEtag],
                  });
                }
              } else if (source == _backup) {
                backupRequests++;
                if (mainRequests <= 2) {
                  respond(request, handler, 503, const Stream.empty(), {});
                } else {
                  respond(request, handler, 302, const Stream.empty(), {
                    'location': [target],
                  });
                }
              } else {
                expect(source, target);
                repairedRequests++;
                expect(request.headers['range'], isNull);
                expect(request.headers['X-Download-Session-Id'], isNull);
                if (request.uri.host == 'cdn.example.test') {
                  expect(request.headers['X-Device-Id'], isNull);
                  expect(request.headers['if-range'], isNull);
                }
                respond(request, handler, 200, Stream.value(bytes), {
                  'etag': [
                    request.uri.host == 'cdn.example.test'
                        ? '"repair"'
                        : info.downloadEtag,
                  ],
                });
              }
            },
          ),
        );
        final file = await download(backupUrl: _backup);
        expect(
          sha256.convert(await file.readAsBytes()).toString(),
          info.sha256,
        );
        expect(mainRequests, 3);
        expect(backupRequests, 3);
        expect(repairedRequests, 1);
        await file.delete();
      }
    },
  );

  test('integrity recovery bounds a redirect cycle', () async {
    var requests = 0;
    final corrupt = Uint8List.fromList(bytes)..[0] = 255;
    http.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          requests++;
          if (request.uri.toString() == _source) {
            respond(request, handler, 200, Stream.value(corrupt), {
              'etag': [info.downloadEtag],
            });
          } else {
            respond(request, handler, 302, const Stream.empty(), {
              'location': [_backup],
            });
          }
        },
      ),
    );
    await expectLater(
      download(backupUrl: _backup),
      throwsA(isA<HttpException>()),
    );
    expect(requests, 7);
    expect(
      await Directory('${directory.path}/app-upgrades').list().toList(),
      isEmpty,
    );
  });

  test(
    'cancellation after detecting corruption stops the clean retry',
    () async {
      var requests = 0;
      final token = CancelToken();
      final corrupt = Uint8List.fromList(bytes)..[0] = 255;
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests++;
            respond(request, handler, 200, Stream.value(corrupt), {
              'content-length': ['${corrupt.length}'],
              'etag': [info.downloadEtag],
            });
          },
        ),
      );

      await expectLater(
        download(
          backupUrl: _backup,
          cancelToken: token,
          diagnostic: (event) {
            if (event.code == 'checksum_retry') {
              token.cancel('test interrupted');
            }
          },
        ),
        throwsA(
          isA<DioException>().having(CancelToken.isCancel, 'cancelled', true),
        ),
      );
      expect(requests, 1);
      expect(
        await Directory('${directory.path}/app-upgrades').list().toList(),
        isEmpty,
      );
    },
  );

  test(
    'recreated downloader retains persisted peer provenance on 206',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final part = File(
        '${directory.path}/app-upgrades/'
        'recovery-${info.sha256.substring(0, 12)}.apk.part',
      );
      await part.parent.create(recursive: true);
      await part.writeAsBytes(bytes.sublist(0, 10), flush: true);
      await prefs.setString(
        _taskKey,
        jsonEncode({
          'releaseId': info.releaseId,
          'slug': info.downloadSlug,
          'sha256': info.sha256,
          'fileSize': info.fileSize,
          'etag': info.downloadEtag,
          'sessionId': _session,
          'httpOrigin': 'https://download.csnas.asia',
          'p2pContributed': true,
        }),
      );
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.headers['range'], 'bytes=10-');
            respond(
              request,
              handler,
              206,
              Stream.value(Uint8List.fromList(bytes.sublist(10))),
              {
                'content-range': ['bytes 10-63/64'],
                'etag': [info.downloadEtag],
                'x-download-session-id': [_session],
              },
            );
          },
        ),
      );
      expect(await (await download()).readAsBytes(), bytes);
      await events.flush();
      expect(reported, isEmpty);
    },
  );

  test(
    'COS interruption cannot report site session bytes or duration',
    () async {
      var siteRequests = 0;
      Stream<Uint8List> interrupted() async* {
        yield Uint8List.fromList(bytes.sublist(0, 10));
        throw const HttpException('interrupted');
      }

      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.uri.host == 'download.csnas.asia') {
              siteRequests++;
              if (siteRequests == 1) {
                respond(request, handler, 200, interrupted(), {
                  'etag': [info.downloadEtag],
                  'x-download-session-id': [_session],
                });
              } else {
                respond(request, handler, 302, const Stream.empty(), {
                  'location': ['https://cdn.example.com/app.apk'],
                });
              }
            } else {
              expect(request.headers.containsKey('X-Device-Id'), isFalse);
              respond(request, handler, 200, interrupted(), {
                'etag': ['"cos"'],
              });
            }
          },
        ),
      );
      await expectLater(download(), throwsA(isA<HttpException>()));
      await events.flush();
      expect(reported, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      final task = jsonDecode(prefs.getString(_taskKey)!) as Map;
      expect(task['nonServiceContributed'], isTrue);
      expect(task['httpOrigin'], 'https://cdn.example.com');
    },
  );

  test(
    'unfinished error body is cancelled within its total read deadline',
    () async {
      var cancelled = false;
      final body = StreamController<Uint8List>(
        onCancel: () {
          cancelled = true;
        },
      );
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            respond(request, handler, 409, body.stream, {});
            body.add(
              Uint8List.fromList(utf8.encode('{"error":"invalid_request"}')),
            );
          },
        ),
      );
      final watch = Stopwatch()..start();
      await expectLater(download(), throwsA(isA<HttpException>()));
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(cancelled, isTrue);
      await body.close();
    },
  );
}

class _BootstrapReaderProbe extends AppUpgradeV40P2PClient {
  _BootstrapReaderProbe(this.probe) : super(isAndroid: false);

  final Future<void> Function(File part, Future<Uint8List?> Function(int) read)
  probe;

  @override
  Future<int> downloadVerifiedPrefix({
    required String downloadUrl,
    required String expectedSlug,
    required String expectedVersion,
    int? expectedVersionCode,
    required int expectedFileSize,
    required String expectedSha256,
    required File partFile,
    required void Function(int, int) onProgress,
    CancelToken? cancelToken,
    Future<void> Function()? beforeP2PWrite,
    Future<Uint8List?> Function(int)? bootstrapPiece,
    Future<void> Function()? bootstrapHandoff,
    P8PRangeReader? p8pRangePiece,
    P8PProgressRangeReader? p8pProgressRangePiece,
    int Function()? bootstrapReceivedBytes,
    AppUpgradeHttpsBootstrapProgress? bootstrapProgress,
    void Function()? bootstrapRejected,
    int bootstrapInitialBytes = 0,
    void Function()? onFileVerified,
  }) async {
    await probe(partFile, bootstrapPiece!);
    return 0;
  }
}
