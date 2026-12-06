import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class AccountSwitchDialog extends StatelessWidget {
  const AccountSwitchDialog({
    required this.title,
    required this.children,
    this.headerAction,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final Widget? headerAction;

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                ?headerAction,
                IconButton(
                  tooltip: '关闭账号切换',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(CupertinoIcons.xmark, size: 18),
                ),
              ],
            ),
            const Divider(height: 10),
            ...children,
          ],
        ),
      ),
    ),
  );
}
