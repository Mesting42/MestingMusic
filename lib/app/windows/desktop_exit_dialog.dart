import 'package:flutter/material.dart';

import 'desktop_glass.dart';

/// Null means cancel. A non-null response always means the user chose exit,
/// with its value indicating whether to remember that choice.
Future<bool?> showDesktopExitDialog(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) => Theme(
    data: ThemeData.dark(useMaterial3: true),
    child: const _DesktopExitDialog(),
  ),
);

class _DesktopExitDialog extends StatefulWidget {
  const _DesktopExitDialog();

  @override
  State<_DesktopExitDialog> createState() => _DesktopExitDialogState();
}

class _DesktopExitDialogState extends State<_DesktopExitDialog> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(20),
    constraints: const BoxConstraints(maxWidth: 380),
    child: DesktopGlass(
      radius: 24,
      tint: const Color(0xE326282D),
      lens: false,
      edgeHighlight: true,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '退出 Mesting Music？',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text('退出后将停止播放。', style: TextStyle(color: Color(0xFFC9CBD1))),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: const Text('不再提示'),
              value: _remember,
              onChanged: (value) => setState(() => _remember = value ?? false),
            ),
            const SizedBox(height: 12),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 10,
              overflowSpacing: 8,
              children: [
                TextButton(
                  autofocus: true,
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFF453A),
                    foregroundColor: const Color(0xFF21100F),
                  ),
                  onPressed: () => Navigator.of(context).pop(_remember),
                  child: const Text('退出'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
