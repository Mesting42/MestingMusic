import '../domain/platform_session.dart';
import 'kugou_official_api.dart';
import 'kugou_social_api.dart';

/// Singer IDs belong to the music catalogue. They never enter user-follow
/// routes, even when a singer's display name matches an account nickname.
class KugouSingerFollowRepository {
  const KugouSingerFollowRepository(this.api);
  final KugouSocialApi api;

  Future<bool> read(PlatformSession owner, String singerId) async {
    final id = _id(singerId);
    final response = await api.relation(
      KugouSocialRoute.singerFollowInfo,
      owner,
      fields: {'singerid': id},
      sealedFields: {'singerid': id},
    );
    api.check(owner);
    final map = response is Map
        ? Map<String, dynamic>.from(response)
        : const {};
    final nested = map['data'] is Map
        ? Map<String, dynamic>.from(map['data'] as Map)
        : const <String, dynamic>{};
    final following =
        map['is_follow'] ??
        map['isFollow'] ??
        map['followed'] ??
        nested['is_follow'] ??
        nested['isFollow'] ??
        nested['followed'];
    return switch (following) {
      1 || '1' => true,
      0 || '0' => false,
      true => true,
      false => false,
      _ => throw const KugouOfficialException('酷狗未返回歌手关注状态，请重试'),
    };
  }

  /// A write receipt is followed by a readback. Only confirmed platform state
  /// changes the visible button, including when a retry follows a lost receipt.
  Future<bool> follow(PlatformSession owner, String singerId) =>
      setFollowing(owner, singerId, true);

  Future<bool> unfollow(PlatformSession owner, String singerId) =>
      setFollowing(owner, singerId, false);

  /// Follow and unfollow use separate official endpoints. Both are confirmed
  /// by a fresh relationship read, including an uncertain earlier receipt.
  Future<bool> setFollowing(
    PlatformSession owner,
    String singerId,
    bool following,
  ) async {
    final id = _id(singerId);
    await api.relation(
      following
          ? KugouSocialRoute.singerFollow
          : KugouSocialRoute.singerUnfollow,
      owner,
      fields: {'singerid': id, 'source': 0},
      sealedFields: {'singerid': id},
    );
    final confirmed = await read(owner, singerId);
    if (confirmed != following) {
      throw KugouOfficialException(
        following ? '酷狗尚未确认关注成功，请重试' : '酷狗尚未确认取消关注，请重试',
      );
    }
    return confirmed;
  }

  int _id(String value) {
    final id = int.tryParse(value);
    if (id == null || id <= 0) {
      throw const KugouOfficialException('歌曲未提供有效歌手编号');
    }
    return id;
  }
}
