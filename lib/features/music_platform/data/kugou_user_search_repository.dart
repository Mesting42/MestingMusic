import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../notifications/notification_models.dart';
import '../../notifications/notification_target.dart';
import '../domain/platform_session.dart';
import 'kugou_official_api.dart';
import 'kugou_social_repository.dart';
import 'platform_category_search.dart';

final kugouUserSearchRepositoryProvider = Provider(
  (ref) => KugouUserSearchRepository(ref.watch(kugouSocialRepositoryProvider)),
);

class KugouUserSearchRepository {
  const KugouUserSearchRepository(this.social);
  final KugouSocialRepository social;

  Future<PlatformCategoryPage> search(
    PlatformSession owner,
    String query, {
    int page = 1,
    Future<void>? abortTrigger,
  }) async {
    final data = await social.api.searchUsers(
      owner,
      query: query,
      page: page,
      abortTrigger: abortTrigger,
    );
    return decodePage(data, page);
  }

  /// SearchUserProtocol.a reads lists and nextpage. Stop at an empty page
  /// even when a stale nextpage points to itself or another empty response.
  static PlatformCategoryPage decodePage(Object? value, int page) {
    if (value is! Map) {
      throw const KugouOfficialException('酷狗未返回用户搜索结果');
    }
    final data = noticeMap(value);
    final raw = data['lists'];
    final next = int.tryParse('${data['nextpage']}') ?? 0;
    if (raw is! List && (raw != null || next != 0)) {
      throw const KugouOfficialException('酷狗返回的用户搜索格式有变化');
    }
    final items = <String, PlatformSearchHit>{};
    for (final row in noticeRows(raw)) {
      final user = KugouContact.fromJson(row);
      if (user == null) continue;
      final fans = int.tryParse('${row['fans']}');
      final displayId = NoticeTarget.identifier(row['display_userid']);
      items[user.id] = PlatformSearchHit(
        kind: PlatformSearchKind.users,
        id: user.id,
        title: user.displayName,
        cover: user.avatar,
        subtitle:
            '酷狗 ID：${displayId.isEmpty ? user.id : displayId}'
            '${fans != null && fans >= 0 ? ' · 粉丝 $fans' : ''}',
        kugouUser: user,
      );
    }
    return PlatformCategoryPage(
      items.values.toList(growable: false),
      null,
      items.isNotEmpty && next > page,
      nextPage: next > page ? next : null,
    );
  }
}
