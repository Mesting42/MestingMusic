import '../../../shared/models/playlist_play_count.dart';
import 'dart:convert';

import '../data/music_platform_api.dart';
import '../domain/platform_search_user.dart';
import 'netease_music_repository.dart';
import 'netease_connection_models.dart';
import 'netease_features_repository.dart';

class NeteaseUserPage<T> {
  const NeteaseUserPage(this.items, this.more, {int? consumed})
    : _consumed = consumed;
  final List<T> items;
  final bool more;
  final int? _consumed;
  int get consumed => _consumed ?? items.length;
}

class NeteasePublicPlaylist {
  const NeteasePublicPlaylist({
    required this.id,
    required this.name,
    required this.cover,
    required this.creator,
    required this.trackCount,
    this.visible = true,
    this.playCount,
  });
  final String id, name, cover, creator;
  final int trackCount;
  final int? playCount;
  final bool visible;
}

class NeteaseArtistProfile {
  const NeteaseArtistProfile({
    required this.name,
    required this.cover,
    required this.bio,
    required this.role,
    this.portrait = '',
    this.userId,
    this.fans,
  });

  final String name, cover, bio, role, portrait;
  final String? userId;
  final int? fans;
}

enum NeteaseProfileSection { music, podcasts, notes }

/// Optional decoration and visibility metadata is fetched separately from the
/// basic profile so a missing customization cannot hide the user's identity.
class NeteaseProfilePresentation {
  const NeteaseProfilePresentation({this.background = '', this.sections});

  final String background;
  final Map<NeteaseProfileSection, int?>? sections;
}

/// Independent from Mesting's own social backend. Every call uses the captured
/// NetEase credential generation, including checks after a late write response.
class NeteaseUserRepository {
  const NeteaseUserRepository(this.music);
  final NeteaseMusicRepository music;
  static void validateId(String id) {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(id)) {
      throw const MusicPlatformException('网易云用户ID无效');
    }
  }

  Future<PlatformSearchUser> profile(String id) async {
    validateId(id);
    final result = await music.call('/user/detail', {'uid': id});
    final profile = NeteaseMusicRepository.object(result['profile']);
    if ('${profile['userId'] ?? ''}' != id) {
      throw const MusicPlatformException('该用户资料暂时不可用');
    }
    return PlatformSearchUser.fromNetease({
      ...profile,
      if (profile['ipLocation'] == null && result['ipLocation'] != null)
        'ipLocation': result['ipLocation'],
    }, level: int.tryParse('${result['level']}'));
  }

  Future<List<NeteaseItem>> publicPodcasts(String id) async {
    validateId(id);
    final result = await _profileRead(_podcastsPath, {
      'userId': int.parse(id),
      'limit': 30,
      'offset': 0,
    });
    final entries = _profileRows(result, 'djRadios', 'count', '播客');
    return [
      for (final radio in entries)
        if (_validId(radio['id']))
          NeteaseItem(
            id: '${radio['id']}',
            name: NeteaseMusicRepository.clean(radio['name']),
            subtitle: NeteaseMusicRepository.clean(radio['desc']),
            cover: '${radio['picUrl'] ?? ''}',
            kind: NeteaseEntity.podcast,
          ),
    ];
  }

  static const _tabsPath = '/api/personal/home/page/tabs';
  static const _backgroundPath = '/api/user/page/pretend/info';
  static const _podcastsPath = '/api/djradio/get/byuser/v1';
  static const _notesPath = '/api/mlog/mymlog/get/v1';

  Future<Map<String, dynamic>> _profileRead(
    String path,
    Map<String, Object?> payload,
  ) => music.api.request(path, payload, expectedCredential: music.credential);

  Future<NeteaseProfilePresentation> profilePresentation(String id) async {
    validateId(id);
    final query = jsonEncode({'userId': int.parse(id)});
    final batch = await _profileRead('/api/batch', {
      _tabsPath: query,
      _backgroundPath: query,
    });
    final tabs = _successfulChildData(batch[_tabsPath])['tabs'];
    final backgroundData = _successfulChildData(batch[_backgroundPath]);
    final background = NeteaseMusicRepository.object(
      backgroundData['backgroundValue'],
    );
    final pictures = background['multiPicValueList'];
    String firstPicture(Iterable<Object?> fields) => fields
        .whereType<String>()
        .map((value) => value.trim())
        .firstWhere(
          (value) =>
              value.startsWith('https://') || value.startsWith('http://'),
          orElse: () => '',
        );
    return NeteaseProfilePresentation(
      background: firstPicture([
        background['videoPic'],
        background['singlePicValue'],
        if (pictures is List) ...pictures,
        background['fullPicValue'],
      ]),
      sections: tabs is List ? _profileSections(tabs) : null,
    );
  }

  static Map<String, dynamic> _successfulChildData(Object? raw) {
    final fields = NeteaseMusicRepository.object(raw);
    if (fields['code'] != null && '${fields['code']}' != '200') return const {};
    return NeteaseMusicRepository.object(fields['data']);
  }

  /// A successful tab list is authoritative for this visitor. An unavailable
  /// tab request stays unknown so the caller can still open either section.
  static Map<NeteaseProfileSection, int?> _profileSections(List tabs) {
    final sections = <NeteaseProfileSection, int?>{
      NeteaseProfileSection.music: null,
    };
    for (final tab in NeteaseMusicRepository.rows(tabs)) {
      final info = NeteaseMusicRepository.object(tab['tabInfo']);
      final title = NeteaseMusicRepository.clean(info['title']);
      final name = '${tab['tabName'] ?? ''}'.toLowerCase();
      final subtitle = NeteaseMusicRepository.object(info['subTitle']);
      final count = int.tryParse('${subtitle['count']}');
      if (title.contains('播客') || name == 'podcast' || name == 'radio') {
        sections[NeteaseProfileSection.podcasts] = count;
      } else if (title.contains('笔记') || name == 'note' || name == 'mlog') {
        sections[NeteaseProfileSection.notes] = count;
      }
    }
    return Map.unmodifiable(sections);
  }

  /// Notes are MLog resources. The legacy event endpoint remains in use for
  /// the separate public activity entry, where normal user events are expected.
  Future<List<String>> publicNotes(String id) async {
    validateId(id);
    final result = await _profileRead(_notesPath, {
      'targetUserId': int.parse(id),
      'limit': 12,
      'time': -1,
    });
    final data = NeteaseMusicRepository.object(result['data']);
    final entries = _profileRows(data, 'mlogs', 'totalCount', '笔记');
    return [for (final entry in entries) ?_noteText(entry['resource'])];
  }

  static String? _noteText(Object? raw) {
    final resource = NeteaseMusicRepository.object(raw);
    if (resource.isEmpty) return null;
    final base = NeteaseMusicRepository.object(resource['mlogBaseData']);
    for (final candidate in [
      base['text'],
      base['desc'],
      resource['text'],
      resource['title'],
    ]) {
      final text = NeteaseMusicRepository.clean(candidate);
      if (text.isNotEmpty) return text;
    }
    return '图文笔记';
  }

  static List<Map<String, dynamic>> _profileRows(
    Map<String, dynamic> payload,
    String field,
    String countField,
    String label,
  ) {
    final list = payload[field];
    if (list is List) return NeteaseMusicRepository.rows(list);
    // The Android payload can omit the array when its explicit count is zero.
    // A missing array alone could also mean the server sent an error envelope.
    if (list == null && int.tryParse('${payload[countField]}') == 0) {
      return const [];
    }
    throw MusicPlatformException('$label列表暂时无法读取');
  }

  Future<NeteaseArtistProfile> artistProfile(String id) async {
    validateId(id);
    final detail = await music.call('/artist/detail', {'id': id});
    final data = NeteaseMusicRepository.object(detail['data']);
    final artist = NeteaseMusicRepository.object(data['artist']);
    final user = NeteaseMusicRepository.object(data['user']);
    final identity = NeteaseMusicRepository.object(data['identify']);
    final counters = await _artistStats(id);
    final fanCount = int.tryParse(
      '${counters['fansCount'] ?? user['followeds']}',
    );
    return NeteaseArtistProfile(
      name: NeteaseMusicRepository.clean(artist['name']),
      cover: NeteaseMusicRepository.clean(artist['cover'] ?? artist['picUrl']),
      // The profile cover can be a wide banner. Retain the portrait separately.
      portrait: NeteaseMusicRepository.clean(
        artist['picUrl'] ?? artist['img1v1Url'],
      ),
      bio: NeteaseMusicRepository.clean(artist['briefDesc']),
      role: NeteaseMusicRepository.clean(identity['imageDesc']),
      userId: _validId(user['userId']) ? '${user['userId']}' : null,
      fans: fanCount != null && fanCount >= 0 ? fanCount : null,
    );
  }

  /// Stats are optional. Preserve already-returned artist identity when the
  /// platform declines a counters read for this account.
  Future<Map<String, dynamic>> _artistStats(String id) async {
    try {
      final result = await music.api.request('/api/artist/detail/dynamic', {
        'id': id,
      }, expectedCredential: music.credential);
      return NeteaseMusicRepository.object(result['data']);
    } on MusicPlatformException {
      return const {};
    }
  }

  /// User events use the profile UID, not an artist ID. Limit the initial
  /// preview to published text the service already returned to this visitor.
  Future<List<String>> publicActivity(String id) async {
    validateId(id);
    final result = await music.call('/user/event', {'uid': id, 'limit': 12});
    if (result['events'] is! List) {
      throw const MusicPlatformException('公开动态暂时无法读取');
    }
    final posts = <String>[];
    for (final event in NeteaseMusicRepository.rows(result['events'])) {
      final encoded = event['json'];
      Object? decoded = encoded;
      if (encoded is String) {
        try {
          decoded = jsonDecode(encoded);
        } on FormatException {
          continue;
        }
      }
      final fields = NeteaseMusicRepository.object(decoded);
      final text = NeteaseMusicRepository.clean(
        fields['msg'] ?? fields['text'],
      );
      if (text.isNotEmpty) posts.add(text);
    }
    return posts;
  }

  Future<NeteasePersonalStats> personalStats(String id) async {
    validateId(id);
    final result = await music.call('/user/detail', {'uid': id});
    final profile = NeteaseMusicRepository.object(result['profile']);
    if ('${profile['userId'] ?? ''}' != id) {
      throw const MusicPlatformException('该账号的关注与粉丝数据暂时不可用');
    }
    return NeteasePersonalStats.fromProfile(profile);
  }

  /// These owner-list methods deliberately retain the established public-user
  /// connection API below. Users and subscribed artists have separate upstream
  /// pagination and identity namespaces; no unsupported mixed search/sort query
  /// is sent to the SDK's user_follow_mixed endpoint.
  Future<NeteaseConnectionPage> personalConnections(
    String id, {
    required bool followers,
    required int offset,
  }) async {
    validateId(id);
    final result = await music.call(
      followers ? '/user/followeds' : '/user/follows',
      {'uid': id, 'offset': offset, 'limit': 30},
    );
    final field = followers ? 'followeds' : 'follow';
    if (result[field] is! List) {
      throw const MusicPlatformException('关注列表暂时不可用，请重试');
    }
    final rows = NeteaseMusicRepository.rows(result[field]);
    return NeteaseConnectionPage(
      items: [
        for (final row in rows)
          if (_validId(row['userId']))
            _userConnection(row, followers: followers),
      ],
      consumed: (result[field] as List).length,
      more: _more(result, (result[field] as List).length, offset),
    );
  }

  Future<NeteaseConnectionPage> subscribedArtists(int offset) async {
    final result = await music.call('/artist/sublist', {
      'offset': offset,
      'limit': 30,
    });
    if (result['data'] is! List) {
      throw const MusicPlatformException('关注歌手暂时不可用，请重试');
    }
    final rows = NeteaseMusicRepository.rows(result['data']);
    return NeteaseConnectionPage(
      items: [
        for (final row in rows)
          if (_validId(row['id']))
            NeteaseConnection(
              id: '${row['id']}',
              name: NeteaseMusicRepository.clean(row['name']),
              kind: NeteaseConnectionKind.artist,
              avatar: '${row['picUrl'] ?? row['img1v1Url'] ?? ''}',
              description: '歌手',
              followedAt: _relationTime(row),
            ),
      ],
      consumed: (result['data'] as List).length,
      more: _more(result, (result['data'] as List).length, offset),
    );
  }

  Future<void> subscribeArtist(String id, bool subscribed) async {
    validateId(id);
    if (music.api.session == null) {
      throw const MusicPlatformException('请先登录网易云');
    }
    final result = await music.call('/artist/sub', {
      'id': id,
      // The embedded allowlisted route uses subscribe, whereas the upstream
      // JavaScript SDK accepts t. Calling /follow for artist IDs is incorrect.
      'subscribe': subscribed,
    });
    if ('${result['code']}' != '200') {
      throw const MusicPlatformException('歌手关注操作未成功，请稍后重试');
    }
  }

  static bool _validId(Object? value) =>
      RegExp(r'^[1-9][0-9]*$').hasMatch('$value');

  static bool _more(Map<String, dynamic> result, int length, int offset) {
    if (result['more'] is bool) return result['more'] as bool;
    if (result['hasMore'] is bool) return result['hasMore'] as bool;
    final total = int.tryParse('${result['count'] ?? result['total']}');
    return total == null ? length >= 30 : offset + length < total;
  }

  static DateTime? _relationTime(Map<String, dynamic> row) {
    final value = int.tryParse(
      '${row['followTime'] ?? row['followedTime'] ?? row['subscribedTime']}',
    );
    // NetEase's explicit relationship times use epoch milliseconds. Reject
    // seconds, ordinals and malformed values instead of inventing a date.
    if (value == null || value < 946684800000 || value > 8640000000000000) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(value);
  }

  static NeteaseConnection _userConnection(
    Map<String, dynamic> row, {
    required bool followers,
  }) {
    final value = PlatformSearchUser.fromNetease({
      ...row,
      // List membership is authoritative even when the row omits these flags.
      if (!followers) 'followed': true,
      if (followers) 'followMe': true,
    });
    return NeteaseConnection(
      id: value.id,
      name: value.nickname,
      kind: NeteaseConnectionKind.user,
      avatar: value.avatar,
      description: value.signature,
      user: value,
      followedAt: _relationTime(row),
    );
  }

  Future<void> follow(String id, bool followed) async {
    validateId(id);
    if (id == music.api.session?.userId) {
      throw const MusicPlatformException('不能关注自己');
    }
    if (music.api.session == null) {
      throw const MusicPlatformException('请先登录网易云');
    }
    final result = await music.call('/follow', {
      'id': id,
      't': followed ? 1 : 0,
    });
    if ('${result['code']}' != '200') {
      throw const MusicPlatformException('关注操作未成功，请稍后重试');
    }
  }

  Future<NeteaseUserPage<NeteasePublicPlaylist>> playlists(
    String id,
    int offset,
  ) async {
    validateId(id);
    final result = await music.call('/user/playlist', {
      'uid': id,
      'offset': offset,
      'limit': 30,
    });
    final values = NeteaseMusicRepository.rows(result['playlist']);
    return NeteaseUserPage(
      [
        for (final row in values)
          if (('${row['privacy'] ?? 0}' == '0' ||
                  '${row['specialType']}' == '5') &&
              '${row['id'] ?? ''}'.isNotEmpty)
            NeteasePublicPlaylist(
              id: '${row['id']}',
              name: '${row['privacy'] ?? 0}' == '0'
                  ? NeteaseMusicRepository.clean(row['name'])
                  : '喜欢的音乐',
              cover: '${row['privacy'] ?? 0}' == '0'
                  ? '${row['coverImgUrl'] ?? ''}'
                  : '',
              creator:
                  '${NeteaseMusicRepository.object(row['creator'])['userId'] ?? ''}',
              trackCount: '${row['privacy'] ?? 0}' == '0'
                  ? int.tryParse('${row['trackCount']}') ?? 0
                  : 0,
              visible: '${row['privacy'] ?? 0}' == '0',
              playCount: '${row['privacy'] ?? 0}' == '0'
                  ? playlistPlayCount(row)
                  : null,
            ),
      ],
      result['more'] == true || (result['more'] == null && values.length == 30),
      consumed: values.length,
    );
  }

  Future<NeteaseUserPage<PlatformSearchUser>> connections(
    String id, {
    required bool followers,
    required int offset,
  }) async {
    validateId(id);
    final result = await music.call(
      followers ? '/user/followeds' : '/user/follows',
      {'uid': id, 'offset': offset, 'limit': 30},
    );
    final rows = NeteaseMusicRepository.rows(
      result[followers ? 'followeds' : 'follow'],
    );
    return NeteaseUserPage(
      rows.map(PlatformSearchUser.fromNetease).toList(),
      result['more'] == true || (result['more'] == null && rows.length == 30),
    );
  }
}
