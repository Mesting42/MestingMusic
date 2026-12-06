import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

/// Durable, copyable feedback for an uncertain write. Informational HUDs hide
/// detail text; these callers supply controlled messages and numeric codes,
/// never raw HTTP exceptions, identifiers, credentials or message contents.
Future<void> showKugouSocialFailure(
  BuildContext context, {
  required String title,
  required String message,
}) => showCupertinoDialog<void>(
  context: context,
  builder: (context) => CupertinoAlertDialog(
    title: Text(title),
    content: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(message),
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: '$title：$message'));
          if (context.mounted) Navigator.pop(context);
        },
        child: const Text('复制错误详情'),
      ),
      CupertinoDialogAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  ),
);
