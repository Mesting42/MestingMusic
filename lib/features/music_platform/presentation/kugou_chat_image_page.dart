import 'package:flutter/material.dart';

import '../domain/kugou_chat_content.dart';
import 'platform_design.dart';

/// View the exact received media object. The chat keeps its own scroll state
/// underneath this route, while InteractiveViewer owns only zoom and pan.
class KugouChatImagePage extends StatelessWidget {
  const KugouChatImagePage(this.image, {super.key});

  final KugouChatImage image;

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    title: image.label,
    musicChrome: false,
    child: InteractiveViewer(
      minScale: 1,
      maxScale: 6,
      child: SizedBox.expand(
        child: Image.network(
          image.uri.toString(),
          fit: BoxFit.contain,
          semanticLabel: image.label,
          errorBuilder: (_, _, _) => Center(child: Text('${image.label}暂不可显示')),
        ),
      ),
    ),
  );
}
