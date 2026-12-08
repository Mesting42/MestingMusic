import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../core/performance/frame_timing_probe.dart';
import '../../auth/presentation/beta_welcome_page.dart';
import '../../auth/presentation/entry_glass.dart';
import '../data/kugou_account_store.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import 'platform_avatar.dart';
import 'platform_login_options_page.dart';
import 'platform_home_visit.dart';
import 'platform_sign_out.dart';
import 'account_switch_dialog.dart';
import 'kugou_standard_authorization_page.dart';
import '../../themes/music_typography.dart';

/// 登录管理页不持有凭据；切换、播放快照和持久化均交给现有账号协调层。
class KugouAccountsPage extends ConsumerStatefulWidget {
  const KugouAccountsPage({this.inDialog = false, super.key});
  final bool inDialog;

  @override
  ConsumerState<KugouAccountsPage> createState() => _KugouAccountsPageState();
}

class _KugouAccountsPageState extends ConsumerState<KugouAccountsPage> {
  bool _managing = false, _busy = false;
  String? _error, _pending;

  Future<void> _run(String key, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _pending = key;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = '操作未完成，请重试。');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _pending = null;
        });
      }
    }
  }

  Future<void> _login() async {
    await Navigator.of(context).push<bool>(
      betaLoginRoute(
        const PlatformLoginOptionsPage(platform: MusicPlatform.kugou),
      ),
    );
    if (mounted) ref.invalidate(savedKugouAccountsProvider);
  }

  Future<void> _switchAccount(String userId) => _run(userId, () async {
    FrameTimingProbe.markTransition('kugou_account_switch');
    final release = ref
        .read(platformPresentationSwitchProvider.notifier)
        .holdUntilReleased();
    try {
      await ref
          .read(platformAccountProvider.notifier)
          .switchKugouAccount(userId);
    } finally {
      release();
    }
  });

  Future<void> _remove(KugouSavedAccount account, bool active) async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: Text(
          '移除${account.nickname.isEmpty ? '这个账号' : '“${account.nickname}”'}的本机登录？',
          style: MusicTypography.titleEmphasis,
        ),
        content: const Text('音乐库、队列、进度、历史和置顶记录会保留。以后登录同一账号可以恢复。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消', style: MusicTypography.regularText),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('移除登录', style: MusicTypography.regularText),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      account.userId,
      () => ref
          .read(platformAccountProvider.notifier)
          .removeKugouAccount(account.userId, wasActive: active),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(savedKugouAccountsProvider);
    final selected = ref.watch(platformAccountProvider).value;
    final colors = Theme.of(context).colorScheme;
    final manageButton = BetaGlassButton(
      height: 44,
      accent: true,
      onPressed: _busy ? null : () => setState(() => _managing = !_managing),
      child: Text(_managing ? '完成' : '管理'),
    );
    final contents = <Widget>[
      ...accounts.when(
        loading: () => const [Center(child: BetaActivityIndicator())],
        error: (_, _) => [
          TextButton(
            onPressed: () => ref.invalidate(savedKugouAccountsProvider),
            child: const Text('账号列表读取失败，重试'),
          ),
        ],
        data: (rows) => _accountPanels(rows, selected, colors),
      ),
      if (_error case final message?)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Semantics(
            liveRegion: true,
            child: Text(message, style: TextStyle(color: colors.error)),
          ),
        ),
    ];
    if (widget.inDialog) {
      return AccountSwitchDialog(
        title: '切换酷狗账号',
        headerAction: manageButton,
        children: contents,
      );
    }
    return EntryChoiceFrame(
      routeKey: const ValueKey('glass-kugou-accounts'),
      headerAction: manageButton,
      children: [
        const EntryBrandHeading(title: '切换酷狗账号'),
        const SizedBox(height: 24),
        ...contents,
      ],
    );
  }

  List<Widget> _accountPanels(
    List<KugouSavedAccount> rows,
    PlatformSession? selected,
    ColorScheme colors,
  ) {
    final owner = selected?.platform == MusicPlatform.kugou ? selected : null;
    // Promote the active row only in the UI. Preserve order in the store.
    final ordered = [
      ...rows.where((row) => row.userId == owner?.userId),
      ...rows.where((row) => row.userId != owner?.userId),
    ];
    return [
      EntryGlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            for (final row in ordered)
              _accountRow(row, active: row.userId == owner?.userId),
            if (ordered.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('添加酷狗账号后，可以在这里切换。'),
              ),
            EntryChoiceTile(
              key: const ValueKey('kugou-add-account'),
              title: '添加账号',
              leading: Icon(CupertinoIcons.add_circled, color: colors.primary),
              trailing: const SizedBox.shrink(),
              onTap: _busy ? null : _login,
            ),
          ],
        ),
      ),
      if (owner != null) AccountSignOutButton(owner: owner, enabled: !_busy),
      if (!widget.inDialog && (owner != null || ordered.isNotEmpty)) ...[
        const SizedBox(height: 14),
        EntryGlassPanel(
          child: Column(
            spacing: 6,
            children: [
              if (owner != null)
                EntryChoiceTile(
                  leading: const Icon(CupertinoIcons.checkmark_shield),
                  title: owner.kugouStandardToken.isEmpty
                      ? '验证酷狗官方功能'
                      : '更新酷狗官方授权',
                  subtitle: '使用同一账号扫码验证听歌统计、等级与徽章。',
                  onTap: _busy
                      ? null
                      : () => openKugouStandardAuthorization(context, owner),
                ),
              if (ordered.isNotEmpty)
                EntryChoiceTile(
                  leading: const Icon(CupertinoIcons.arrow_clockwise),
                  title: '重新登录账号',
                  subtitle: '登录同一账号会更新凭据，保留本机音乐数据。',
                  onTap: _busy ? null : _login,
                ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _accountRow(KugouSavedAccount row, {required bool active}) {
    final color = Theme.of(context).colorScheme.primary;
    return EntryChoiceTile(
      key: ValueKey('kugou-account-${row.userId}'),
      leading: PlatformAvatar(
        url: active
            ? ref.watch(platformAccountAvatarProvider('kugou:${row.userId}'))
            : row.avatarUrl,
        size: 46,
      ),
      title: row.nickname.isEmpty ? '酷狗账号' : row.nickname,
      subtitle:
          '${row.methodLabel}${row.standardAuthorized ? ' · 已保存官版授权' : ''}',
      selected: active,
      busy: _pending == row.userId,
      onTap: _managing || _busy || active
          ? null
          : () => _switchAccount(row.userId),
      trailing: _managing
          ? IconButton(
              tooltip: '移除本机登录',
              onPressed: _busy ? null : () => _remove(row, active),
              icon: const Icon(CupertinoIcons.minus_circle),
            )
          : active
          ? const EntryCurrentStatus('当前登录')
          : Text(
              '切换',
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
    );
  }
}
