import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../domain/lrc_parser.dart';
import '../domain/lyrics_document.dart';
import 'downloaded_lyrics_store.dart';

typedef LyricsJsonRequest =
    Future<Map<String, dynamic>> Function(
      String path,
      Map<String, String> query,
    );

class LyricsRepository {
  LyricsRepository({
    required http.Client client,
    required String kugouApiBaseUrl,
    required String neteaseApiBaseUrl,
    String kugouPublicLyricsBaseUrl = 'https://lyrics.kugou.com',
    LrcParser parser = const LrcParser(),
    LyricsJsonRequest? kugouRequest,
    LyricsJsonRequest? neteaseRequest,
    Future<String> Function(String id)? qishuiRequest,
  }) : _client = client,
       _kugouApiBaseUrl = _normalizeBaseUrl(kugouApiBaseUrl),
       _neteaseApiBaseUrl = _normalizeBaseUrl(neteaseApiBaseUrl),
       _kugouPublicLyricsBaseUrl = _normalizeBaseUrl(kugouPublicLyricsBaseUrl),
       _parser = parser,
       _kugouRequest = kugouRequest,
       _neteaseRequest = neteaseRequest,
       _qishuiRequest = qishuiRequest;

  final http.Client _client;
  final String _kugouApiBaseUrl;
  final String _neteaseApiBaseUrl;
  final String _kugouPublicLyricsBaseUrl;
  final LrcParser _parser;
  final LyricsJsonRequest? _kugouRequest;
  final LyricsJsonRequest? _neteaseRequest;
  final Future<String> Function(String id)? _qishuiRequest;
  final Map<String, LyricsDocument> _cache = {};

  Future<LyricsDocument> loadAsset(String assetPath) async {
    if (assetPath.trim().isEmpty) {
      return const LyricsDocument(lines: [], isSynced: false);
    }
    final cached = _cache[assetPath];
    if (cached != null) return cached;
    final uri = Uri.tryParse(assetPath);
    final netease = uri?.scheme == 'mesting-lyrics' && uri?.host == 'netease';
    final payload = netease ? await _loadNeteasePayload(uri!) : null;
    final source = payload == null
        ? await loadText(assetPath)
        : payload.original;
    final original = _parser.parse(source);
    final translation = payload?.translation;
    final document = translation == null || translation.isEmpty
        ? original
        : _withTranslation(original, _parser.parse(translation));
    _cache[assetPath] = document;
    return document;
  }

  Future<String> loadText(String locator) async {
    if (locator.trim().isEmpty) return '';
    final uri = Uri.tryParse(locator);
    if (uri?.scheme == DownloadedLyricsStore.scheme) {
      final audio = uri!.queryParameters['audio'];
      final saved = audio == null
          ? null
          : await const DownloadedLyricsStore().read(audio);
      if (saved != null) return saved;
      locator = uri.queryParameters['fallback'] ?? '';
    }
    if (locator.trim().isEmpty) return '';
    final fallback = Uri.tryParse(locator);
    return fallback?.scheme == 'mesting-lyrics'
        ? _loadRemoteLyrics(fallback!)
        : rootBundle.loadString(locator);
  }

  Future<String> _loadRemoteLyrics(Uri locator) {
    return switch (locator.host) {
      'kugou' => _loadKugouLyrics(locator),
      'netease' => _loadNeteaseLyrics(locator),
      'qishui' =>
        _qishuiRequest?.call(locator.pathSegments.firstOrNull ?? '') ??
            Future.error(const LyricsUnavailableException('请先切换到汽水账号')),
      _ => throw LyricsUnavailableException('未知歌词来源：${locator.host}'),
    };
  }

  Future<String> _loadKugouLyrics(Uri locator) async {
    final hash = locator.pathSegments.firstOrNull ?? '';
    if (hash.isEmpty) {
      throw const LyricsUnavailableException('酷狗歌词参数不完整');
    }

    if (_kugouRequest != null || _kugouApiBaseUrl.isNotEmpty) {
      try {
        return await _loadKugouLyricsFromHostedApi(locator, hash);
      } on Object {
        // The public lyrics service keeps online lyrics usable when a private
        // deployment is missing or temporarily unavailable.
      }
    }

    return _loadKugouLyricsFromPublicApi(locator, hash);
  }

  Future<String> _loadKugouLyricsFromHostedApi(Uri locator, String hash) async {
    final search = await _getKugouJson('/search/lyric', {
      'hash': hash,
      'album_audio_id': locator.queryParameters['albumAudioId'] ?? '0',
      'duration': locator.queryParameters['durationMs'] ?? '0',
      'man': 'no',
    });
    final candidates = search['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const LyricsUnavailableException('酷狗暂未提供这首歌的歌词');
    }
    final candidate = _asMap(candidates.first);
    final lyricId = candidate?['id']?.toString() ?? '';
    final accessKey = candidate?['accesskey']?.toString() ?? '';
    if (lyricId.isEmpty || accessKey.isEmpty) {
      throw const LyricsUnavailableException('酷狗歌词参数不完整');
    }

    final lyric = await _getKugouJson('/lyric', {
      'id': lyricId,
      'accesskey': accessKey,
      'fmt': 'lrc',
      'decode': 'true',
    });
    final decoded = lyric['decodeContent']?.toString() ?? '';
    if (decoded.trim().isNotEmpty) return decoded;
    final encoded = lyric['content']?.toString() ?? '';
    if (encoded.isNotEmpty) {
      try {
        return utf8.decode(base64Decode(encoded));
      } on FormatException {
        // Continue to the user-facing unavailable state below.
      }
    }
    throw const LyricsUnavailableException('酷狗暂未提供可读取的歌词');
  }

  /// An injected transport lets the Beta use the embedded adapter without
  /// importing its server/account implementation into the lyrics feature.
  Future<Map<String, dynamic>> _getKugouJson(
    String path,
    Map<String, String> query,
  ) {
    final request = _kugouRequest;
    return request != null
        ? request(path, query)
        : _getJson(_endpoint(_kugouApiBaseUrl, path, query));
  }

  Future<String> _loadKugouLyricsFromPublicApi(Uri locator, String hash) async {
    final search = await _getJson(
      _endpoint(_kugouPublicLyricsBaseUrl, '/search', {
        'ver': '1',
        'man': 'no',
        'client': 'pc',
        'keyword': '',
        'duration': locator.queryParameters['durationMs'] ?? '0',
        'hash': hash,
      }),
    );
    final candidates = search['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const LyricsUnavailableException('酷狗暂未提供这首歌的歌词');
    }
    final candidate = _asMap(candidates.first);
    final lyricId = candidate?['id']?.toString() ?? '';
    final accessKey = candidate?['accesskey']?.toString() ?? '';
    if (lyricId.isEmpty || accessKey.isEmpty) {
      throw const LyricsUnavailableException('酷狗歌词参数不完整');
    }

    final lyric = await _getJson(
      _endpoint(_kugouPublicLyricsBaseUrl, '/download', {
        'ver': '1',
        'client': 'pc',
        'id': lyricId,
        'accesskey': accessKey,
        'fmt': 'lrc',
        'charset': 'utf8',
      }),
    );
    return _decodeKugouLyrics(lyric);
  }

  static String _decodeKugouLyrics(Map<String, Object?> lyric) {
    final decoded = lyric['decodeContent']?.toString() ?? '';
    if (decoded.trim().isNotEmpty) return decoded;
    final encoded = lyric['content']?.toString() ?? '';
    if (encoded.isNotEmpty) {
      try {
        return utf8.decode(base64Decode(encoded));
      } on FormatException {
        // Continue to the user-facing unavailable state below.
      }
    }
    throw const LyricsUnavailableException('酷狗暂未提供可读取的歌词');
  }

  Future<String> _loadNeteaseLyrics(Uri locator) async {
    return (await _loadNeteasePayload(locator)).original;
  }

  Future<({String original, String? translation})> _loadNeteasePayload(
    Uri locator,
  ) async {
    if (_neteaseRequest == null && _neteaseApiBaseUrl.isEmpty) {
      throw const LyricsUnavailableException('网易云歌词服务尚未配置');
    }
    final songId = locator.pathSegments.firstOrNull ?? '';
    if (songId.isEmpty) {
      throw const LyricsUnavailableException('网易云歌词参数不完整');
    }
    var payload = _neteaseRequest != null
        ? await _neteaseRequest(
            locator.queryParameters.containsKey('cloudUid')
                ? '/cloud/lyric'
                : '/lyric',
            {
              'id': songId,
              if (locator.queryParameters['cloudUid'] != null)
                'uid': locator.queryParameters['cloudUid']!,
            },
          )
        : await _getJson(
            _endpoint(_neteaseApiBaseUrl, '/lyric/new', {'id': songId}),
          );
    var lrc = _asMap(payload['lrc']);
    var source =
        lrc?['lyric']?.toString() ??
        _asMap(payload['data'])?['lyric']?.toString() ??
        '';
    if (source.trim().isEmpty &&
        locator.queryParameters.containsKey('cloudUid') &&
        _neteaseRequest != null) {
      payload = await _neteaseRequest('/lyric', {'id': songId});
      lrc = _asMap(payload['lrc']);
      source = lrc?['lyric']?.toString() ?? '';
    }
    final wordTiming = _asMap(payload['yrc'])?['lyric']?.toString().trim();
    if (wordTiming != null && wordTiming.isNotEmpty) {
      source = '$source\n$wordTiming';
    }
    if (source.trim().isEmpty) {
      throw const LyricsUnavailableException('网易云暂未提供这首歌的歌词');
    }
    return (
      original: source,
      translation: _asMap(payload['tlyric'])?['lyric']?.toString().trim(),
    );
  }

  LyricsDocument _withTranslation(
    LyricsDocument original,
    LyricsDocument translation,
  ) {
    // NetEase aligns translated rows by LRC start time. Some responses have
    // a small YRC offset, so accept a nearby line without carrying old text
    // forward across instrumental gaps.
    if (!original.isSynced || !translation.isSynced) return original;
    String? find(Duration time) {
      final previous = translation.activeIndexAt(time);
      final next = previous + 1;
      const tolerance = Duration(milliseconds: 160);
      final before = previous < 0 ? null : translation.lines[previous];
      final after = next >= translation.lines.length
          ? null
          : translation.lines[next];
      if (after != null &&
          after.time - time <= tolerance &&
          (before == null || after.time - time < time - before.time)) {
        return after.text;
      }
      return before != null && time - before.time <= tolerance
          ? before.text
          : null;
    }

    return LyricsDocument(
      isSynced: true,
      lines: [
        for (final line in original.lines)
          LyricsLine(
            time: line.time,
            text: line.text,
            endTime: line.endTime,
            words: line.words,
            translation: find(line.time),
          ),
      ],
    );
  }

  Future<Map<String, Object?>> _getJson(Uri uri) async {
    late final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 10));
    } on Object {
      throw const LyricsUnavailableException('歌词服务暂时无法连接');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const LyricsUnavailableException('歌词服务暂时无法连接');
    }
    try {
      return _asMap(jsonDecode(utf8.decode(response.bodyBytes))) ?? const {};
    } on FormatException {
      throw const LyricsUnavailableException('歌词服务返回内容异常');
    }
  }

  static Uri _endpoint(
    String baseUrl,
    String endpoint,
    Map<String, String> queryParameters,
  ) {
    final base = Uri.parse(baseUrl);
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(
      path: '$basePath$endpoint',
      queryParameters: queryParameters,
    );
  }

  static String _normalizeBaseUrl(String value) {
    final trimmed = value.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  static Map<String, Object?>? _asMap(Object? value) {
    if (value is! Map) return null;
    return value.map((key, value) => MapEntry(key.toString(), value));
  }
}

class LyricsUnavailableException implements Exception {
  const LyricsUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}
