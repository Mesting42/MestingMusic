import 'package:flutter/material.dart';

import 'kugou_chat_emoji_panel.dart';

/// Room and private chats render the same complete official emoji catalogue.
class KugouRoomEmojiPanel extends StatelessWidget {
  const KugouRoomEmojiPanel({required this.onSelected, super.key});

  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: KugouChatEmojiPanel(onSelected: onSelected),
    ),
  );
}
