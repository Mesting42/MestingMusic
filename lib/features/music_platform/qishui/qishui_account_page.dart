import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../music_platform_providers.dart';
import '../platform_profile_provider.dart';
import '../presentation/current_platform_account_page.dart';
import '../presentation/platform_sign_out.dart';
import 'qishui_page_scope.dart';

/// Shared account-management entry for Soda. It never shows the other
/// platforms' credential formats, QR authorizations or profile-write forms.
class QishuiAccountPage extends ConsumerStatefulWidget {
  const QishuiAccountPage({super.key});
  @override
  ConsumerState<QishuiAccountPage> createState() => _QishuiAccountPageState();
}

class _QishuiAccountPageState extends ConsumerState<QishuiAccountPage>
    with QishuiOwnedPage<QishuiAccountPage> {
  bool _busy = false;
  String? _error;
  Future<void> _logout() async {
    final owner = ref.read(platformAccountProvider).value;
    if (_busy || !ownerCurrent || owner == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final done = await signOutWithLastLogin(
        context,
        ref.read(platformAccountProvider.notifier),
        owner,
      );
      if (mounted) {
        if (done) {
          Navigator.of(context).maybePop();
        } else {
          setState(() => _error = '本机未能保存「上次登录账号」');
        }
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = platformLogoutMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!watchOwner()) return changedAccount();
    final account = ref.watch(platformAccountProvider).value;
    final profile = ref.watch(platformProfileProvider).value;
    if (account == null) return changedAccount();
    return CurrentPlatformAccountSurface(
      owner: account,
      name: profile?.nickname ?? account.nickname,
      avatarUrl: profile?.avatarUrl ?? account.avatarUrl,
      working: _busy,
      loggingOut: _busy,
      onLogout: _logout,
      onRefresh: () => ref.invalidate(platformProfileProvider),
      refreshLabel: '刷新账号资料',
      status: _error,
      hasError: _error != null,
    );
  }
}
