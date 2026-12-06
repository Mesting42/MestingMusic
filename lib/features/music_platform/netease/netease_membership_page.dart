import 'netease_membership_prompt.dart';
import '../domain/membership_badge.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../membership_badge_provider.dart';
import '../presentation/animated_membership_badge.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../presentation/platform_design.dart';
import '../presentation/platform_feedback.dart';
import 'netease_fallback.dart';
import 'netease_playback_options.dart';
import '../../themes/music_typography.dart';

/// Compatibility name for existing account surfaces. Official membership wins
/// over the local display setting; missing/failed platform facts stay absent.
class NeteaseLocalSvipBadge extends ConsumerWidget {
  const NeteaseLocalSvipBadge({this.inline = false, super.key});
  final bool inline;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tier = ref.watch(membershipPresentationTierProvider);
    if (tier == null) return const SizedBox.shrink();
    return Padding(
      padding: inline ? EdgeInsets.zero : const EdgeInsets.only(top: 8),
      child: AnimatedMembershipBadge(tier: tier),
    );
  }
}

/// Official account information and local playback preferences have separate
/// providers. A local setting can never grant an official feature.
class NeteaseMembershipPage extends ConsumerStatefulWidget {
  const NeteaseMembershipPage({super.key});
  @override
  ConsumerState<NeteaseMembershipPage> createState() =>
      _NeteaseMembershipPageState();
}

class _NeteaseMembershipPageState extends ConsumerState<NeteaseMembershipPage>
    with WidgetsBindingObserver {
  final _uids = TextEditingController();
  late final String? _owner;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _owner = ref.read(platformAccountProvider).value?.ownerId;
    _uids.text = ref
        .read(neteaseLocalMembershipSettingsProvider)
        .allowedUids
        .join(', ');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uids.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _current) {
      ref.invalidate(neteaseOfficialMembershipProvider);
    }
  }

  bool get _current =>
      ref.read(platformAccountProvider).value?.ownerId == _owner;
  Future<void> _change(Future<void> Function() action) async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted && _current) showPlatformFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(platformAccountProvider).value;
    if (!_current || account?.platform != MusicPlatform.netease) {
      return const PlatformPageFrame(
        title: '我的会员',
        child: Center(child: Text('请使用当前网易云账号重新打开')),
      );
    }
    final settings = ref.watch(neteaseLocalMembershipSettingsProvider);
    final enabled = ref.watch(neteaseLocalSvipProvider);
    final uid = account!.userId;
    return PlatformPageFrame(
      title: '我的会员',
      backgroundColor: Theme.of(context).brightness == Brightness.light
          ? Colors.white
          : null,
      actions: [
        BetaGlassCircleButton(
          label: '刷新网易云会员信息',
          icon: const Icon(Icons.refresh_rounded),
          onPressed:
              ref.watch(
                neteaseOfficialMembershipProvider.select(
                  (state) => state.isLoading,
                ),
              )
              ? null
              : () => ref.invalidate(neteaseOfficialMembershipProvider),
        ),
      ],
      child: ListView(
        padding: BetaContentInsets.musicPaddingOf(
          context,
          EdgeInsets.fromLTRB(22, 12, 22, 180),
        ),
        children: [
          _OfficialMembershipCard(account: account, localEnabled: enabled),
          const SizedBox(height: 26),
          const Text(
            '本地功能',
            style: TextStyle(
              fontSize: MusicTypography.bodySize,
              fontWeight: MusicTypography.titleWeight,
            ),
          ),
          const SizedBox(height: 12),
          PlatformPanel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            child: Column(
              children: [
                BetaSwitchTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('当前账号启用本地功能'),
                  subtitle: Text(
                    settings.allowedUids.isNotEmpty &&
                            !settings.allowedUids.contains(uid)
                        ? '当前 UID 不在指定名单中，修改名单后生效'
                        : '启用时同时开启同曲补源',
                  ),
                  value: settings.accounts[uid] ?? true,
                  onChanged: _busy
                      ? null
                      : (value) => _change(() async {
                          await ref
                              .read(
                                neteaseLocalMembershipSettingsProvider.notifier,
                              )
                              .setEnabled(uid, value);
                          if (value && mounted && _current) {
                            await ref
                                .read(neteaseFallbackEnabledProvider.notifier)
                                .setEnabled(true);
                          }
                        }),
                ),
                const Divider(height: 1),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.high_quality_outlined),
                  title: Text('无损与高品质音源选择'),
                  subtitle: Text('实际音质以音源提供的文件为准'),
                ),
                const Divider(height: 1),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.multitrack_audio),
                  title: Text('同曲完整版本补源'),
                  subtitle: Text('官方 → 新音源 → BugPk，保留网易云收藏与评论关联'),
                ),
                const Divider(height: 1),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.badge_outlined),
                  title: Text('本地会员铭牌'),
                  subtitle: Text('官版确认无会员时，按对应 UID 的设置展示'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            contextMenuBuilder: buildBetaEditingMenu,
            selectionControls: mestingTextSelectionControls,
            controller: _uids,
            enabled: !_busy,
            keyboardType: TextInputType.text,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '生效 UID',
              hintText: '多个 UID 用逗号分隔',
              helperText: '可选。留空时所有网易云账号均可使用各自的本地开关',
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 18),
          BetaGlassButton(
            key: const ValueKey('local-svip-save-uids'),
            loading: _busy,
            onPressed: _busy
                ? null
                : () => _change(
                    () => ref
                        .read(neteaseLocalMembershipSettingsProvider.notifier)
                        .setAllowedUids(_uids.text),
                  ),
            child: const Text('保存 UID 范围'),
          ),
        ],
      ),
    );
  }
}

class _OfficialMembershipCard extends ConsumerWidget {
  const _OfficialMembershipCard({
    required this.account,
    required this.localEnabled,
  });
  final PlatformSession account;
  final bool localEnabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(neteaseOfficialMembershipProvider);
    final theme = Theme.of(context);
    final membership = state.isLoading || state.hasError ? null : state.value;
    final tier = membership?.tier;
    final name = account.nickname.trim().isEmpty ? '网易云音乐账号' : account.nickname;
    final expiration = membership?.expiresAt?.toLocal();
    final level = membership?.level;
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final accent = dark ? const Color(0xFFFFB5C2) : const Color(0xFF9C3852);
    final tint = Color.alphaBlend(
      accent.withValues(alpha: dark ? .11 : .07),
      scheme.surface,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        border: Border.all(color: accent.withValues(alpha: .16)),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 6),
                      if (tier != null)
                        Row(
                          children: [
                            Icon(Icons.circle, size: 8, color: accent),
                            const SizedBox(width: 8),
                            const Flexible(child: Text('网易云官方会员')),
                          ],
                        )
                      else if (state.isLoading)
                        const Text('正在查询网易云官方会员')
                      else if (membership == null)
                        const Text('暂未确认网易云官方会员状态')
                      else
                        const Text('当前账号未开通网易云官方会员'),
                    ],
                  ),
                ),
                if (tier != null && level != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Text(
                          'Lv.$level',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: accent,
                            fontWeight: MusicTypography.titleWeight,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (!state.isLoading && membership == null) ...[
              TextButton(
                onPressed: () =>
                    ref.invalidate(neteaseOfficialMembershipProvider),
                child: const Text('重新查询'),
              ),
            ],
            if (membership != null && tier == null && localEnabled) ...[
              const SizedBox(height: 8),
              const AnimatedMembershipBadge(tier: MembershipBadgeTier.supreme),
            ],
            const SizedBox(height: 14),
            Divider(height: 1, color: accent.withValues(alpha: .18)),
            const SizedBox(height: 10),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                if (tier != null && expiration != null)
                  Text(
                    '有效期至 ${expiration.year} 年 ${expiration.month} 月 ${expiration.day} 日',
                    style: theme.textTheme.bodySmall,
                  ),
                BetaGlassButton(
                  label: '查看网易云官方会员权益',
                  onPressed: () => openNeteaseOfficialMembership(context),
                  height: 40,
                  horizontalPadding: 12,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('官方权益'),
                      SizedBox(width: 3),
                      Icon(Icons.chevron_right_rounded, size: 16),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
