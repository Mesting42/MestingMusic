import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/beta_welcome_page.dart';
import '../../auth/presentation/entry_glass.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import 'platform_avatar.dart';
import 'platform_home_visit.dart';
import 'platform_login_options_page.dart';
import 'platform_sign_out.dart';
import 'account_switch_dialog.dart';

class NeteaseAccountsPage extends ConsumerStatefulWidget {
  const NeteaseAccountsPage({super.key});

  @override
  ConsumerState<NeteaseAccountsPage> createState() => _NeteaseAccountsState();
}

class _NeteaseAccountsState extends ConsumerState<NeteaseAccountsPage> {
  String? _switching, _error;

  Future<void> _add() async {
    await Navigator.of(context).push<bool>(
      betaLoginRoute(
        const PlatformLoginOptionsPage(platform: MusicPlatform.netease),
      ),
    );
  }

  Future<void> _select(PlatformSession row) async {
    if (_switching != null) return;
    setState(() {
      _switching = row.userId;
      _error = null;
    });
    final release = ref
        .read(platformPresentationSwitchProvider.notifier)
        .holdUntilReleased();
    try {
      await ref
          .read(platformAccountProvider.notifier)
          .switchNeteaseAccount(row.userId);
    } on Object {
      if (mounted) setState(() => _error = '暂时无法切换账号，请重试。');
    } finally {
      release();
      if (mounted) setState(() => _switching = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedNeteaseAccountsProvider);
    final session = ref.watch(platformAccountProvider).value;
    final active = session?.platform == MusicPlatform.netease ? session : null;
    return AccountSwitchDialog(
      title: '切换网易云账号',
      children: [
        EntryGlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              ...saved.when(
                loading: () => const [
                  Center(child: CupertinoActivityIndicator()),
                ],
                error: (_, _) => [
                  TextButton(
                    onPressed: () =>
                        ref.invalidate(savedNeteaseAccountsProvider),
                    child: const Text('账号列表读取失败，重试'),
                  ),
                ],
                data: (rows) {
                  final ordered = [
                    ...rows.where((row) => row.ownerId == active?.ownerId),
                    ...rows.where((row) => row.ownerId != active?.ownerId),
                  ];
                  return [
                    for (final row in ordered)
                      EntryChoiceTile(
                        key: ValueKey('netease-account-${row.userId}'),
                        title: row.nickname.isEmpty ? '网易云账号' : row.nickname,
                        leading: PlatformAvatar(
                          url: row.ownerId == active?.ownerId
                              ? ref.watch(
                                  platformAccountAvatarProvider(row.ownerId),
                                )
                              : row.avatarUrl,
                          size: 42,
                        ),
                        selected: row.ownerId == active?.ownerId,
                        busy: _switching == row.userId,
                        onTap:
                            row.ownerId == active?.ownerId || _switching != null
                            ? null
                            : () => _select(row),
                        trailing: Icon(
                          row.ownerId == active?.ownerId
                              ? CupertinoIcons.check_mark_circled_solid
                              : CupertinoIcons.circle,
                        ),
                      ),
                  ];
                },
              ),
              EntryChoiceTile(
                key: const ValueKey('netease-add-account'),
                title: '添加账号',
                leading: const Icon(CupertinoIcons.plus),
                trailing: const SizedBox.shrink(),
                onTap: _switching == null ? _add : null,
              ),
              if (_error case final error?)
                Semantics(liveRegion: true, child: Text(error)),
              if (active != null)
                AccountSignOutButton(
                  owner: active,
                  enabled: _switching == null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
