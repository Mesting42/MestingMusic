import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../presentation/platform_feedback.dart';

/// All official-rights actions share one fixed official destination.
Future<void> openNeteaseOfficialMembership(BuildContext context) async {
  try {
    await const MethodChannel(
      'com.mesting.music/netease_creator',
    ).invokeMethod<void>('membership');
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

Future<void> showNeteaseOfficialMembershipPrompt(BuildContext context) async {
  final open = await showLiquidGlassBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '请开通网易云官方 VIP 后使用该音质',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          const Text('此项权益属于网易云音乐官方账号。Mesting Music 的本地会员铭牌不提供该权限。'),
          const SizedBox(height: 20),
          BetaGlassButton(
            onPressed: () => Navigator.pop(sheet, true),
            child: const Text('查看网易云官方会员'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(sheet, false),
            child: const Text('取消'),
          ),
        ],
      ),
    ),
  );
  if (context.mounted && open == true) {
    await openNeteaseOfficialMembership(context);
  }
}
