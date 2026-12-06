// Reused formal receive fixture; deterministic RTC transport, not native Windows WebRTC.
// ignore_for_file: unused_element
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ring_download_sdk/compat.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_receive_buffer.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_upload_budget.dart';


const _url = 'https://download.csnas.asia/music-windows/download';
const _self = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _other = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _Harness harness;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('ring-windows-protocol-');
    harness = _Harness(directory);
    harness.network = AppUpgradeP2PNetwork.unknown;
  });
  tearDown(() async {
    await harness.client.close();
    await harness.events.close();
    await _settle();
    expect(harness.peers.every((p) => p.closed && p.disposed), true);
    await directory.delete(recursive: true);
  });
  for (final network in [
    AppUpgradeP2PNetwork.unknown,
    AppUpgradeP2PNetwork.wifiMetered,
  ]) {
    test(
      'Windows framed receive verifies full SHA on $network without uploading',
      () async {
        harness.network = network;
        expect(await harness.downloadPrefix(), harness.bytes.length);
        expect(await harness.part.readAsBytes(), harness.bytes);
        expect(harness.client.lastDownloadUsedP2P, true);
        expect(harness.body('session')['share_enabled'], false);
        expect(harness.body('session')['pieces'], isEmpty);
        expect(
          harness.peers.expand((p) => p.channel.sent).where((m) => m.isBinary),
          isEmpty,
        );
      },
    );
  }
  test('Windows build mismatch makes no session or peer', () async {
    harness.manifestOverride['version_code'] = 233;
    expect(await harness.downloadPrefix(), 0);
    expect(harness.paths, isNot(contains('session')));
    expect(harness.peers, isEmpty);
    expect(harness.logs.any((e) => e.code == 'manifest_build_mismatch'), true);
  });
  test('Windows corrupt first piece never becomes verified bytes', () async {
    harness.corruptIndex = 0;
    expect(await harness.downloadPrefix(), 0);
    expect(await harness.part.exists() ? await harness.part.length() : 0, 0);
  });
  test(
    'Windows cancel releases peers and keeps only the verified prefix',
    () async {
      harness.bytes = Uint8List.fromList(
        List.generate(5 * AppUpgradeP2PManifest.chunkSize + 79, (i) => i % 251),
      );
      harness.dropIndex = 2;
      final cancel = CancelToken();
      final task = harness.downloadPrefix(cancelToken: cancel);
      final assertion = expectLater(task, throwsA(isA<DioException>()));
      await _waitUntil(
        () => harness.peers.any(
          (p) => p.channel.sent.any(
            (m) =>
                !m.isBinary &&
                [
                  'get-piece',
                  'get-pieces',
                ].contains((jsonDecode(m.text) as Map)['type']),
          ),
        ),
      );
      cancel.cancel();
      await assertion;
      await _settle();
      final count = await harness.part.length();
      expect(count % AppUpgradeP2PManifest.chunkSize, 0);
      expect(count, lessThan(harness.bytes.length));
      expect(harness.body('outcome')['outcome'], 'client_interrupted');
      expect(harness.body('leave'), isEmpty);
    },
  );
}

Future<void> _waitUntil(bool Function() ready, {int attempts = 200}) async {
  for (var i = 0; i < attempts && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(
    ready(),
    true,
    reason: 'Wait for the actual session after async file verification',
  );
}

Future<void> _settle() async {
  for (var index = 0; index < 12; index++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Simulated signaling/service responses plus framed DataChannels verify the
/// production scheduler. They intentionally do not claim real ICE/NAT success.
class _Harness {
  _Harness(this.directory) {
    bytes = Uint8List.fromList(
      List.generate(
        AppUpgradeP2PManifest.chunkSize + 79,
        (index) => index % 251,
      ),
    );
    dio.interceptors.add(InterceptorsWrapper(onRequest: _http));
    client = makeClient();
  }
  final Directory directory;
  final Dio dio = Dio();
  final events = StreamController<dynamic>.broadcast();
  final List<RequestOptions> requests = [];
  final List<AppUpgradeP2PDiagnostic> logs = [];
  final List<_FakePeer> peers = [];
  final List<Map<String, dynamic>> peerConfigurations = [];
  final List<Map<String, dynamic>> signals = [];
  final List<Map<String, dynamic>> remoteCandidates = [];
  List<RTCIceCandidate> localIceCandidates = [];
  bool signalRemoteCandidates = false;
  bool serverTrickleSession = false;
  final seedCandidates = <Map<String, dynamic>>[];
  bool legacyPeer = false;
  String channelLabel = AppUpgradeP2PManifest.channelLabel;
  Future<void>? seedGate, sessionGate, peersGate;
  Duration remoteDescriptionDelay = Duration.zero;
  void enableTrickle({int budgetMs = 8000}) {
    manifestOverride.addAll({
      'trickle_ice_supported': true,
      'trickle_ice_protocol_version': 1,
      'p2p_connect_timeout_ms': budgetMs,
      'p2p_ice_gather_timeout_ms': 6000,
    });
  }

  Future<void> waitForPath(String path) async {
    for (var i = 0; i < 200 && !paths.contains(path); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(paths, contains(path));
  }

  late Uint8List _bytes;
  late String _payloadSha;
  late List<String> _pieceHashes;
  Uint8List get bytes => _bytes;
  set bytes(Uint8List value) {
    _bytes = value;
    _payloadSha = sha256.convert(value).toString();
    const pieceSize = AppUpgradeP2PManifest.chunkSize;
    _pieceHashes = [
      for (var offset = 0; offset < value.length; offset += pieceSize)
        sha256
            .convert(
              Uint8List.sublistView(
                value,
                offset,
                (offset + pieceSize).clamp(0, value.length),
              ),
            )
            .toString(),
    ];
  }

  late AppUpgradeV40P2PClient client;
  AppUpgradeP2PNetwork network = AppUpgradeP2PNetwork.wifiUnmetered;
  Future<void>? networkReadGate;
  int networkReadCount = 0;
  Map<String, dynamic> manifestOverride = {};
  final mainManifestOverride = <String, dynamic>{};
  Future<void>? mainManifestGate, backupManifestGate;
  int primaryManifestStatus = 200;
  Iterable<RequestOptions> get manifestRequests =>
      requests.where((r) => r.uri.pathSegments.last == 'manifest');
  Iterable<RequestOptions> get controlRequests =>
      requests.where((r) => r.uri.pathSegments.last != 'manifest');
  int? artifactBuild;
  bool advertisePeer = false,
      rejectSignal = false,
      seedBusy = false,
      failCandidatePosts = false,
      peersDisabled = false,
      incomingOffer = false;
  int? dropIndex, corruptIndex;
  Duration pieceDelay = Duration.zero;
  Future<void>? outcomeGate;
  Future<void>? uploadReportGate;
  int uploadReportStatus = 200, uploadReportTimeouts = 0;
  int reportedUploadBytes = 0;
  bool sessionUnauthorized = false;
  String? serverError;
  List<int> advertisedPieces = [0, 1];
  int? switchToCellularAtIndex;
  bool iceNeverCompletes = false;
  bool sessionShareDenied = false;
  Duration iceDelay = Duration.zero;
  bool callbackOnly = false;
  bool emitGatherCallbacks = true, stateQueryNeverReturns = false;
  Future<void>? creationGate;
  int sessionTimeouts = 0, outcomeTimeouts = 0;
  bool outcomeConflict = false;
  bool rejectDiagnostics = false;
  File get part => File('${directory.path}/test.exe.part');
  List<String> get paths =>
      requests.map((request) => request.uri.pathSegments.last).toList();
  Map<String, dynamic> get manifestJson => {
    'status': 'ok',
    'auto_start': true,
    'protocol_version': 1,
    'app_slug': 'music-windows',
    'version': 'test',
    'platform': 'windows',
    'artifact_type': 'exe',
    'version_code': 232,
    'file_size': bytes.length,
    'sha256': _payloadSha,
    'chunk_size': AppUpgradeP2PManifest.chunkSize,
    'piece_hashes': _pieceHashes,
    'stun_urls': [
      'stun:download.csnas.asia:3479',
      'stun:download1.csnas.asia:3479',
    ],
    'peer_api_base': '/api/app/music-windows/p2p',
    'server_seed_url':
        'https://download.csnas.asia/api/app/music-windows/p2p/server-offer',
    'fallback_url': _url,
    ...manifestOverride,
  };
  AppUpgradeInfo get info => AppUpgradeInfo(
    releaseId: 'test-release',
    versionName: 'test',
    versionCode: 8900,
    downloadVersionCode: artifactBuild,
    releaseNotes: '',
    forceUpdate: false,
    downloadUrl: _url,
    fileSize: bytes.length,
    sha256: _payloadSha,
    downloadProtocol: 'APK_SERVICE_V40',
    downloadSlug: 'music-windows',
    downloadEtag: '"release-test"',
  );
  AppUpgradeP2PManifest parsedManifest() => AppUpgradeP2PManifest.parse(
    manifestJson,
    origin: 'https://download.csnas.asia',
    slug: 'music-windows',
    version: 'test',
    fileSize: bytes.length,
    sha256: _payloadSha,
  );
  Map body(String path) =>
      requests
              .lastWhere((request) => request.uri.pathSegments.last == path)
              .data
          as Map;
  AppUpgradeV40P2PClient makeClient({
    AppUpgradeReceiveBufferFactory? receiveBufferFactory,
    AppUpgradeUploadBudget? uploadBudget,
    bool enableP8P = false,
    Duration sourceTimeout = const Duration(seconds: 3),
    Duration? sharingDuration = Duration.zero,
    AppUpgradeP2PTimeouts? timeouts,
  }) => AppUpgradeV40P2PClient(
    dio: dio,
    isAndroid: false,
    platformSupported: true,
    allowSharing: false,
    receiveBufferFactory: receiveBufferFactory,
    uploadBudget: uploadBudget,
    enableP8P: enableP8P,
    networkReader: () async {
      networkReadCount++;
      await networkReadGate;
      return network;
    },
    networkEvents: events.stream,
    diagnostic: logs.add,
    timeouts:
        timeouts ??
        AppUpgradeP2PTimeouts(
          rtcOperation: sourceTimeout,
          iceGathering: sourceTimeout,
          answer: sourceTimeout,
          channel: sourceTimeout,
          transfer: sourceTimeout,
        ),
    sharingDuration: sharingDuration,
    peerFactory: (configuration) async {
      peerConfigurations.add(configuration);
      final peer = _FakePeer(this);
      peers.add(peer);
      await creationGate;
      return peer;
    },
  );
  Future<int> downloadPrefix({
    String url = _url,
    CancelToken? cancelToken,
    void Function(int, int)? onProgress,
  }) => client.downloadVerifiedPrefix(
    downloadUrl: url,
    expectedSlug: 'music-windows',
    expectedVersion: 'test',
    expectedVersionCode: 232,
    expectedFileSize: bytes.length,
    expectedSha256: _payloadSha,
    partFile: part,
    onProgress: onProgress ?? (_, _) {},
    cancelToken: cancelToken,
  );

  Future<void> _http(
    RequestOptions request,
    RequestInterceptorHandler handler,
  ) async {
    requests.add(request);
    final endpoint = request.uri.pathSegments.last;
    Object data = {'ok': true};
    var status = 200;
    switch (endpoint) {
      case 'manifest':
        final main = request.uri.host == 'download.csnas.asia';
        final gate = main ? mainManifestGate : backupManifestGate;
        if (gate != null) await gate;
        if (main && primaryManifestStatus != 200) {
          status = primaryManifestStatus;
          data = {'error': 'manifest_temporarily_unavailable'};
          break;
        }
        data = main ? {...manifestJson, ...mainManifestOverride} : manifestJson;
      case 'session':
        await sessionGate;
        if (sessionTimeouts-- > 0) {
          handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            ),
          );
          return;
        }
        status = sessionTimeouts < -1 ? 200 : 201;
        data = {
          'session_id': _self,
          'token': '$_self.secret_not_logged',
          'heartbeat_interval': 20,
          if (sessionShareDenied) 'share_enabled': false,
          if (serverTrickleSession) 'server_trickle_supported': true,
        };
      case 'peers':
        await peersGate;
        if (sessionUnauthorized) {
          status = 401;
          data = {'error': 'invalid_session'};
        } else if (peersDisabled) {
          status = 503;
          data = {'error': 'p2p_disabled'};
        } else {
          data = {
            'peers': advertisePeer
                ? [
                    {
                      'peer_id': _other,
                      'pieces': advertisedPieces,
                      if (manifestOverride['trickle_ice_supported'] == true &&
                          !legacyPeer)
                        'trickle_ice_supported': true,
                    },
                  ]
                : [],
          };
        }
      case 'signals':
        if (incomingOffer) {
          incomingOffer = false;
          signals.add({
            'from_peer_id': _other,
            'type': 'offer',
            'sdp': 'v=0\r\nc=IN IP4 192.168.1.99',
            if (manifestOverride['trickle_ice_supported'] == true &&
                !legacyPeer)
              'trickle_ice': true,
          });
        }
        data = {
          'signals': List<Map<String, dynamic>>.from(signals),
          'candidates': List<Map<String, dynamic>>.from(remoteCandidates),
          if (serverTrickleSession)
            'server_candidates': List<Map<String, dynamic>>.from(
              seedCandidates,
            ),
        };
        signals.clear();
        remoteCandidates.clear();
      case 'signal':
        if (rejectSignal) {
          status = 404;
          data = {'error': 'peer_not_available'};
        } else {
          status = 202;
          if ((request.data as Map)['type'] == 'offer') {
            signals.add({
              'from_peer_id': _other,
              'type': 'answer',
              'sdp': 'v=0',
            });
            if (signalRemoteCandidates) {
              final candidate = {
                'from_peer_id': _other,
                'candidate': {
                  'candidate': 'candidate:9 1 udp 1 192.168.1.98 4321 typ host',
                  'sdpMid': '0',
                  'sdpMLineIndex': 0,
                },
              };
              remoteCandidates.addAll([
                candidate,
                candidate,
                {'from_peer_id': _other, 'candidate': null},
              ]);
            }
          }
        }
      case 'server-offer':
        await seedGate;
        if (serverError != null) {
          status = 503;
          data = {'error': serverError};
        } else if (seedBusy) {
          status = 503;
          data = {'error': 'server_seed_busy'};
        } else {
          data = {
            'type': 'answer',
            'sdp': 'v=0',
            'data_channel': 'lifering-apk-p2p-v1',
          };
        }
      case 'candidate':
      case 'server-candidate':
        if (failCandidatePosts) {
          status = 503;
          data = {'error': 'server_seed_unavailable'};
        }
      case 'peer-upload-report':
        await uploadReportGate;
        if (uploadReportTimeouts-- > 0) {
          handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            ),
          );
          return;
        }
        status = uploadReportStatus;
        if (status == 200) {
          final count = (request.data as Map)['uploaded_bytes'] as int;
          if (count > reportedUploadBytes) reportedUploadBytes = count;
        } else {
          data = {'error': 'optional_route_unavailable'};
        }
      case 'outcome':
        if (rejectDiagnostics &&
            (request.data as Map).containsKey('diagnostics')) {
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 400,
              data: {'error': 'invalid_p2p_diagnostics'},
            ),
          );
          return;
        }
        if (outcomeTimeouts-- > 0) {
          handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            ),
          );
          return;
        }
        if (outcomeGate != null) await outcomeGate;
        status = outcomeConflict
            ? 409
            : outcomeTimeouts < -1
            ? 200
            : 201;
        if (outcomeConflict) data = {'error': 'outcome_conflict'};
      case 'leave':
        final outcome = (request.data as Map)['outcome'];
        if (outcome != null &&
            outcome != 'client_interrupted' &&
            outcome != 'https_fallback') {
          status = 400;
          data = {'error': 'invalid_outcome'};
        }
    }
    handler.resolve(
      Response(requestOptions: request, statusCode: status, data: data),
    );
  }
}

class _FakePeer extends RTCPeerConnection {
  _FakePeer(this.harness) : channel = _FakeChannel(harness);
  final _Harness harness;
  final _FakeChannel channel;
  RTCSessionDescription? local;
  bool closed = false, disposed = false;
  bool failClose = false, failDispose = false;
  int closeCalls = 0, disposeCalls = 0;
  Future<void>? closeGate, disposeGate;
  bool gatherComplete = false;
  Timer? gatherTimer;
  bool remoteSet = false, candidateBeforeDescription = false;
  final List<RTCIceCandidate> addedCandidates = [];
  @override
  Future<RTCDataChannel> createDataChannel(
    String label,
    RTCDataChannelInit init,
  ) async {
    expect(label, 'lifering-apk-p2p-v1');
    expect(init.ordered, true);
    expect(init.maxRetransmits, -1);
    return channel;
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async => RTCSessionDescription('v=0\r\na=partial', 'offer');
  @override
  Future<RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async => RTCSessionDescription('v=0', 'answer');
  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    local = description;
    for (final candidate in harness.localIceCandidates) {
      onIceCandidate?.call(candidate);
    }
    if (harness.emitGatherCallbacks) {
      onIceGatheringState?.call(
        RTCIceGatheringState.RTCIceGatheringStateGathering,
      );
    }
    if (!harness.iceNeverCompletes) {
      void complete() {
        gatherComplete = true;
        if (harness.emitGatherCallbacks) {
          onIceGatheringState?.call(
            RTCIceGatheringState.RTCIceGatheringStateComplete,
          );
        }
      }

      if (harness.iceDelay == Duration.zero) {
        complete();
      } else {
        gatherTimer = Timer(harness.iceDelay, complete);
      }
    }
  }

  @override
  Future<RTCSessionDescription?> getLocalDescription() async => gatherComplete
      ? RTCSessionDescription(
          'v=0\r\na=candidate:1 1 udp 1 192.168.1.99 1234 typ host\r\na=candidate:2 1 udp 1 2001:db8::99 1234 typ host\r\n',
          local?.type,
        )
      : local;
  @override
  Future<RTCIceGatheringState?> getIceGatheringState() async =>
      harness.stateQueryNeverReturns
      ? await Completer<RTCIceGatheringState?>().future
      : !gatherComplete || harness.callbackOnly
      ? RTCIceGatheringState.RTCIceGatheringStateGathering
      : RTCIceGatheringState.RTCIceGatheringStateComplete;
  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    await Future<void>.delayed(harness.remoteDescriptionDelay);
    remoteSet = true;
    onIceConnectionState?.call(
      RTCIceConnectionState.RTCIceConnectionStateConnected,
    );
    channel.open();
    if (description.type == 'offer') onDataChannel?.call(channel);
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    candidateBeforeDescription |= !remoteSet;
    addedCandidates.add(candidate);
  }

  @override
  Future<void> close() async {
    closeCalls++;
    closed = true;
    gatherTimer?.cancel();
    if (closeGate != null) await closeGate;
    if (failClose) throw StateError('Native close rejected');
    await channel.close();
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (disposeGate != null) await disposeGate;
    if (failDispose) throw StateError('Native dispose rejected');
    disposed = closed = true;
    gatherTimer?.cancel();
    await channel.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeChannel extends RTCDataChannel {
  _FakeChannel(this.harness) {
    stateChangeStream = _states.stream;
  }
  final _Harness harness;
  final _states = StreamController<RTCDataChannelState>.broadcast();
  final List<RTCDataChannelMessage> sent = [];
  void Function(Map)? onControlSent;
  void Function(RTCDataChannelMessage)? onQueued;
  Future<void>? binarySendGate;
  int? rejectBinarySendAt;
  int binarySendAttempts = 0;
  int cachedBufferedBytes = 0, nativeBufferedBytes = 0;
  int nativeBufferQueries = 0, maxNativeBufferedBytes = 0;
  int? nativeDrainPerQuery;
  bool nativeBufferError = false;
  Future<int>? nativeBufferGate;
  void Function()? onNativeBufferQuery;
  int get binaryBytes =>
      sent.where((m) => m.isBinary).fold(0, (n, m) => n + m.binary.length);
  int get pieceEnds => sent
      .where(
        (m) =>
            !m.isBinary && (jsonDecode(m.text) as Map)['type'] == 'piece-end',
      )
      .length;
  RTCDataChannelState _state = RTCDataChannelState.RTCDataChannelConnecting;
  @override
  RTCDataChannelState get state => _state;
  @override
  String get label => harness.channelLabel;
  @override
  int get id => 1;
  @override
  int get bufferedAmount => cachedBufferedBytes;
  @override
  Future<int> getBufferedAmount() async {
    nativeBufferQueries++;
    onNativeBufferQuery?.call();
    if (nativeBufferError) throw StateError('Native query unavailable');
    if (nativeBufferGate != null) return await nativeBufferGate!;
    final observed = nativeBufferedBytes;
    // Simulate independent native drainage; never update the event cache.
    if (nativeDrainPerQuery != null) {
      nativeBufferedBytes = (nativeBufferedBytes - nativeDrainPerQuery!).clamp(
        0,
        1 << 30,
      );
    } else if (observed > 0 && cachedBufferedBytes != 0) {
      nativeBufferedBytes = 0;
    }
    return observed;
  }

  void open() {
    _state = RTCDataChannelState.RTCDataChannelOpen;
    _states.add(_state);
  }

  void receiveText(Map<String, Object?> body) =>
      onMessage?.call(RTCDataChannelMessage(jsonEncode(body)));
  @override
  Future<void> send(RTCDataChannelMessage message) async {
    if (message.isBinary) {
      binarySendAttempts++;
      if (binarySendGate != null) await binarySendGate;
      if (binarySendAttempts == rejectBinarySendAt) {
        throw StateError('Native payload send rejected');
      }
      nativeBufferedBytes += message.binary.length;
      if (nativeBufferedBytes > maxNativeBufferedBytes) {
        maxNativeBufferedBytes = nativeBufferedBytes;
      }
      // Normal test channels drain natively, without requiring event delivery.
      if (nativeBufferGate == null && nativeDrainPerQuery == null) {
        nativeBufferedBytes = 0;
      }
    }
    sent.add(message);
    onQueued?.call(message);
    if (message.isBinary) return;
    final control = jsonDecode(message.text) as Map;
    onControlSent?.call(control);
    if (control['type'] != 'get-piece' && control['type'] != 'get-pieces') {
      return;
    }
    final indices = control['type'] == 'get-pieces'
        ? (control['indices'] as List).cast<int>()
        : [control['index'] as int];
    if (harness.pieceDelay != Duration.zero) {
      // Sending a control message queues it; remote transfer happens later.
      unawaited(_respond(indices));
      return;
    }
    await _respond(indices);
  }

  Future<void> _respond(List<int> indices) async {
    for (final index in indices) {
      if (harness.pieceDelay != Duration.zero) {
        await Future<void>.delayed(harness.pieceDelay);
      }
      if (_state == RTCDataChannelState.RTCDataChannelClosed) return;
      if (harness.switchToCellularAtIndex == index) {
        harness.network = AppUpgradeP2PNetwork.cellular;
        harness.events.add('cellular');
        await _settle();
      }
      if (harness.dropIndex == index) return;
      final start = index * AppUpgradeP2PManifest.chunkSize;
      final end = (start + AppUpgradeP2PManifest.chunkSize).clamp(
        0,
        harness.bytes.length,
      );
      final bytes = Uint8List.fromList(harness.bytes.sublist(start, end));
      if (harness.corruptIndex == index) bytes[0] ^= 1;
      receiveText({
        'type': 'piece-start',
        'index': index,
        'size': bytes.length,
      });
      for (var offset = 0; offset < bytes.length; offset += 48 * 1024) {
        onMessage?.call(
          RTCDataChannelMessage.fromBinary(
            Uint8List.sublistView(
              bytes,
              offset,
              (offset + 48 * 1024).clamp(0, bytes.length),
            ),
          ),
        );
      }
      receiveText({'type': 'piece-end', 'index': index});
    }
  }

  @override
  Future<void> close() async {
    if (_state == RTCDataChannelState.RTCDataChannelClosed) return;
    _state = RTCDataChannelState.RTCDataChannelClosed;
    onDataChannelState?.call(_state);
    await _states.close();
  }
}
