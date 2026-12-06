import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/entry_glass.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';

String platformLogoutMessage(Object error) =>
    error is PlatformLogoutFailure ? error.message : '暂时无法退出，请重试';

class AccountSignOutButton extends ConsumerStatefulWidget {
  const AccountSignOutButton({
    required this.owner,
    this.enabled = true,
    this.inPlatformSwitcher = false,
    super.key,
  });

  final PlatformSession owner;
  final bool enabled;

  /// Reuse the account confirmation from the platform switcher row.
  final bool inPlatformSwitcher;

  @override
  ConsumerState<AccountSignOutButton> createState() => _AccountSignOutState();
}

class _AccountSignOutState extends ConsumerState<AccountSignOutButton> {
  bool _confirming = false;
  bool _busy = false;

  Future<void> _signOut() async {
    if (_confirming || _busy) return;
    final owner = widget.owner;
    _confirming = true;
    try {
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: const Text('退出登录？'),
          content: const Text('其他已保存的账号仍可切换。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('退出登录'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);
      final current = ref.read(platformAccountProvider).value;
      if (current?.ownerId != owner.ownerId || current?.token != owner.token) {
        throw StateError('Account changed during confirmation');
      }
      final success = await signOutWithLastLogin(
        context,
        ref.read(platformAccountProvider.notifier),
        owner,
      );
      if (success && mounted) await Navigator.maybePop(context);
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(platformLogoutMessage(error))));
      }
    } finally {
      _confirming = false;
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.inPlatformSwitcher) {
      // The switcher uses NetEase brand red for this action on every platform.
      const error = Color(0xffe60026);
      return EntryChoiceTile(
        key: const ValueKey('platform-switch-sign-out'),
        title: _busy ? '正在退出…' : '退出当前登录',
        leading: Icon(Icons.logout_rounded, color: error, size: 23),
        trailing: const SizedBox.shrink(),
        titleColor: error,
        busy: _busy,
        onTap: widget.enabled && !_busy ? _signOut : null,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          const Divider(),
          TextButton(
            onPressed: widget.enabled && !_busy ? _signOut : null,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(_busy ? '正在退出…' : '退出登录'),
          ),
        ],
      ),
    );
  }
}

/// A recovery-write failure leaves the active login untouched. Only an
/// explicit choice can proceed without saving a one-tap recovery record.
Future<bool> signOutWithLastLogin(
  BuildContext context,
  PlatformAccountController controller,
  PlatformSession owner,
) async {
  try {
    await controller.signOutAndRemember();
    return true;
  } on PlatformLogoutFailure catch (error) {
    if (!error.canSkipRemembering || !context.mounted) rethrow;
    final proceed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('无法保存上次登录账号'),
        content: const Text('之后可通过原平台方式重新登录。本机音乐数据会保留。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('暂不退出'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('仅退出'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return false;
    await controller.signOutWithoutRemembering(owner);
    return true;
  }
}
