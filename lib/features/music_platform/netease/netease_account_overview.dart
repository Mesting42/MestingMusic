import '../../../shared/widgets/beta_content_insets.dart';
import 'dart:math' as math;
import '../../../core/cache/cached_browse_provider.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../platform_backend_providers.dart';
import '../music_platform_providers.dart';
import '../domain/platform_session.dart';
import '../presentation/platform_design.dart';
import '../presentation/listening_level_card.dart';
import '../data/music_platform_api.dart';
import 'netease_music_repository.dart';
import 'netease_profile_cache.dart';
import 'full/netease_manual_routes.dart';

/// Official account level is independent of membership and the local SVIP
/// switch. Missing fields remain unknown, including progress requirements.
class NeteaseAccountLevel {
  const NeteaseAccountLevel(this.level, this.data);
  final int level;
  final Map<String, dynamic> data;
  static NeteaseAccountLevel? parse(Map<String, dynamic> payload) {
    final data = NeteaseMusicRepository.object(payload['data']);
    final level = int.tryParse('${data['level']}');
    return level == null || level < 0 || level > 10
        ? null
        : NeteaseAccountLevel(level, data);
  }

  int? remaining(String next, String now) {
    final n = int.tryParse('${data[next]}'),
        current = int.tryParse('${data[now]}');
    return n == null || current == null ? null : math.max(0, n - current);
  }

  int? get songsRemaining => remaining('nextPlayCount', 'nowPlayCount');
  int? get daysRemaining => remaining('nextLoginCount', 'nowLoginCount');
  String get benefits => '${data['info'] ?? ''}'
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .trim();

  List<String> get benefitItems => benefits
      .split(RegExp(r'[\$\r\n]+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

class NeteaseAccountOverview {
  const NeteaseAccountOverview(
    this.profile,
    this.level,
    this.counts,
    this.failed,
  );
  final Map<String, dynamic> profile, counts;
  final NeteaseAccountLevel? level;
  final List<String> failed;
}

/// Separate read requests avoid a fragile batch transport and permit partial
/// results. The repository's credential guard also rejects an account switch
/// between these requests; no exception payload is exposed to the screen.
Future<NeteaseAccountOverview> loadNeteaseAccountOverview(
  NeteaseMusicRepository music,
) async {
  final failed = <String>[];
  Future<Map<String, dynamic>> read(String route, String section) async {
    try {
      final contract = neteaseCompleteContract(route, const {});
      if (contract == null) throw const MusicPlatformException('此账号信息暂不可用');
      return await music.api.request(
        contract.path,
        contract.data,
        weapi: contract.weapi,
        expectedCredential: music.credential,
      );
    } catch (_) {
      failed.add(section);
      return {};
    }
  }

  final result = await Future.wait([
    read('/user/account', '账号资料'),
    read('/user/level', '账号等级'),
    read('/user/subcount', '收藏数量'),
  ]);
  if (music.api.session?.credentialId != music.credential) {
    throw const MusicPlatformException('账号已变化，请重新打开页面');
  }
  final level = NeteaseAccountLevel.parse(result[1]);
  if (level == null && !failed.contains('账号等级')) failed.add('账号等级');
  return NeteaseAccountOverview(
    NeteaseMusicRepository.object(result[0]['profile']),
    level,
    result[2],
    List.unmodifiable(failed),
  );
}

final neteaseAccountOverviewProvider = FutureProvider.autoDispose((ref) async {
  final account = await ref.watch(platformAccountProvider.future);
  final music = ref.watch(neteaseMusicRepositoryProvider);
  final cache = ref.watch(neteaseProfileCacheProvider);
  final overview = await cachedBrowse(
    ref,
    () => loadNeteaseAccountOverview(music),
  );
  if (!ref.mounted || account?.platform != MusicPlatform.netease) {
    return overview;
  }
  if (music.api.session?.credentialId != music.credential ||
      ref.read(platformAccountProvider).value?.ownerId != account!.ownerId ||
      ref.read(platformAccountProvider).value?.token != account.token) {
    throw const MusicPlatformException('账号已变化，请重新打开页面');
  }
  final level = overview.level;
  if (level != null) {
    cache?.store(account.ownerId, NeteaseProfileField.level, level.data);
    return overview;
  }
  final cachedLevel = cachedNeteaseAccountLevel(cache, account.ownerId);
  if (cachedLevel == null) return overview;
  return NeteaseAccountOverview(
    overview.profile,
    cachedLevel,
    overview.counts,
    overview.failed,
  );
}, retry: (_, _) => null);

NeteaseAccountLevel? cachedNeteaseAccountLevel(
  NeteaseProfileCache? cache,
  String owner,
) {
  final value = cache?.read(owner, NeteaseProfileField.level)?.value;
  return NeteaseAccountLevel.parse({'data': value});
}

class NeteaseAccountOverviewPage extends ConsumerWidget {
  const NeteaseAccountOverviewPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PlatformPageFrame(
    title: '听歌等级',
    centerTitle: true,
    backgroundColor: Theme.of(context).brightness == Brightness.light
        ? Colors.white
        : null,
    actions: [
      BetaGlassCircleButton(
        label: '刷新等级',
        icon: const Icon(CupertinoIcons.refresh),
        onPressed: () => ref.invalidate(neteaseAccountOverviewProvider),
      ),
    ],
    child: ref
        .watch(neteaseAccountOverviewProvider)
        .when(
          loading: () => const Center(child: CupertinoActivityIndicator()),
          error: (_, _) => Center(
            child: BetaGlassButton(
              onPressed: () => ref.invalidate(neteaseAccountOverviewProvider),
              child: const Text('账号信息暂时无法加载，点击重试'),
            ),
          ),
          data: (value) {
            final level = value.level;
            const countLabels = {
              'createdPlaylistCount': '创建歌单',
              'subPlaylistCount': '收藏歌单',
              'artistCount': '收藏歌手',
              'mvCount': '收藏 MV',
              'albumCount': '收藏专辑',
              'djRadioCount': '收藏播客',
            };
            return ListView(
              padding: BetaContentInsets.musicPaddingOf(
                context,
                const EdgeInsets.fromLTRB(22, 20, 22, 40),
              ),
              children: [
                ListeningLevelIdentity(
                  name: '${value.profile['nickname'] ?? '网易云账号'}',
                  avatar: '${value.profile['avatarUrl'] ?? ''}',
                  platform: '网易云音乐',
                ),
                const SizedBox(height: 20),
                ListeningLevelCard(
                  key: const ValueKey('netease-account-level'),
                  level: level?.level,
                  nextLevel: level != null && level.level < 10
                      ? level.level + 1
                      : null,
                  accent: neteaseLevelAccent,
                  progress: level == null
                      ? null
                      : _NeteaseLevelRail(level: level.level),
                  requirements: [
                    if (level != null && level.level < 10) ...[
                      ListeningLevelFact(
                        label: '升级还需收听',
                        value: switch (level.songsRemaining) {
                          final int songs => '$songs 首',
                          null => '暂未提供',
                        },
                      ),
                      const SizedBox(height: 8),
                      ListeningLevelFact(
                        label: '登录天数',
                        value: switch (level.daysRemaining) {
                          null => '暂未提供',
                          0 => '已达标',
                          final int days => '还需 $days 天',
                        },
                      ),
                    ] else if (level != null)
                      const Text('已达到最高等级'),
                  ],
                ),
                if (level != null && level.benefitItems.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text('当前等级权益', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  _NeteaseLevelBenefits(items: level.benefitItems),
                ],
                const SizedBox(height: 22),
                Text('收藏概览', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                if (countLabels.keys.any((key) => value.counts[key] is num))
                  ListeningLevelMetrics(
                    entries: [
                      for (final entry in countLabels.entries)
                        if (value.counts[entry.key] is num)
                          (
                            label: entry.value,
                            value: '${value.counts[entry.key]}',
                          ),
                    ],
                  )
                else
                  const Text('收藏数量暂未获取'),
                if (value.failed.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('${value.failed.join('、')}暂时无法加载，其余内容已保留。'),
                  const SizedBox(height: 12),
                  BetaGlassButton(
                    onPressed: () =>
                        ref.invalidate(neteaseAccountOverviewProvider),
                    child: const Text('重新加载'),
                  ),
                ],
              ],
            );
          },
        ),
  );
}

/// At large text sizes there is room for the current and endpoint labels.
/// The precise current level remains visible in the heading in all layouts.
class _NeteaseLevelRail extends StatelessWidget {
  const _NeteaseLevelRail({required this.level});
  final int level;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = listeningLevelInk(context, neteaseLevelAccent);
    final current = level.clamp(0, 10);
    // Keep the actual level in view when the scale needs fewer labels.
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final ticks = current >= 7
        ? [7, if (textScale < 1.6) 8, if (current == 9) 9, 10]
        : [0, if (current > 1) current, 10];
    if (!ticks.contains(current)) ticks.insert(1, current);
    ticks.sort();
    final first = ticks.first;
    double position(int tick) => (tick - first) / (10 - first);
    return Semantics(
      label: '当前等级 Lv.$level',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          children: [
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(17),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final tick in ticks)
                    Align(
                      alignment: Alignment(position(tick) * 2 - 1, 0),
                      child: Text(
                        'Lv.$tick',
                        style: TextStyle(
                          fontSize: 12,
                          color: tick == current
                              ? accent
                              : scheme.onSurfaceVariant,
                          fontWeight: tick == current
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            SizedBox(
              height: 12,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: LinearProgressIndicator(
                        value: position(current),
                        color: accent,
                        backgroundColor: accent.withValues(alpha: .17),
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  for (final tick in ticks)
                    Align(
                      alignment: Alignment(position(tick) * 2 - 1, 0),
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tick == current ? accent : scheme.surface,
                          border: Border.all(
                            color: tick <= current
                                ? accent
                                : scheme.outlineVariant,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NeteaseLevelBenefits extends StatelessWidget {
  const _NeteaseLevelBenefits({required this.items});
  final List<String> items;

  /// Only recognized benefit formats get an emphasized amount. New server
  /// wording stays intact and is rendered as an ordinary text tile.
  (String, String)? _amountFor(String text) {
    final cloud = RegExp(
      r'^(\d+(?:\.\d+)?)\s*G(?:B)?\s*(.*网盘.*)$',
    ).firstMatch(text);
    if (cloud != null) return ('${cloud[1]} GB', cloud[2]!);
    final blacklist = RegExp(r'^(黑名单上限)\s*(\d+)$').firstMatch(text);
    if (blacklist != null) return ('${blacklist[2]} 人', blacklist[1]!);
    final coupon = RegExp(
      r'^(.*?)\s*(满\s*\d+\s*减\s*\d+\s*元?)(.*优惠券)$',
    ).firstMatch(text);
    if (coupon != null) return (coupon[2]!, '${coupon[1]}${coupon[3]}');
    final coins = RegExp(r'^价值\s*(\d+)\s*云贝$').firstMatch(text);
    if (coins != null) return ('${coins[1]} 云贝', '等级权益');
    return null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final pair =
          constraints.maxWidth >= 270 &&
          MediaQuery.textScalerOf(context).scale(14) <= 20;
      final width = pair
          ? (constraints.maxWidth - 10) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final item in items)
            SizedBox(
              width: width,
              child: ListeningLevelSurface(
                padding: const EdgeInsets.all(12),
                child: switch (_amountFor(item)) {
                  (final amount, final label) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        amount,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(label, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                  null => Text(item),
                },
              ),
            ),
        ],
      );
    },
  );
}
