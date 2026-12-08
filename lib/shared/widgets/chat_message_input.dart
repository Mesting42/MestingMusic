import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'beta_activity_indicator.dart';
import 'beta_text_editing.dart';

/// Shared private-chat geometry only. Platform owners keep drafts, uploads,
/// recording, permission checks and sending in their own controllers.
class ChatMessageInput extends StatelessWidget {
  const ChatMessageInput({
    required this.controller,
    required this.hintText,
    required this.disabled,
    required this.sending,
    required this.emojiButton,
    required this.onSend,
    super.key,
  });

  final TextEditingController controller;
  final String hintText;
  final bool disabled, sending;
  final Widget emojiButton;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('chat-message-input'),
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: Row(
      children: [
        SizedBox.square(dimension: 48, child: emojiButton),
        Expanded(
          child: TextField(
            controller: controller,
            enabled: !disabled,
            contextMenuBuilder: buildBetaEditingMenu,
            selectionControls: mestingTextSelectionControls,
            maxLength: 1000,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) {
              if (!disabled) onSend();
            },
            decoration: InputDecoration(
              hintText: hintText,
              filled: false,
              isDense: true,
              counterText: '',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsetsDirectional.only(end: 10),
            ),
          ),
        ),
        // A tight 48px end cap shares the capsule's exact right edge. Neither
        // the IconButton theme nor a surrounding Padding may inset this cap.
        SizedBox.square(
          dimension: 48,
          child: IconButton.filled(
            key: const ValueKey('chat-message-send'),
            tooltip: '发送消息',
            style: IconButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size.square(48),
              maximumSize: const Size.square(48),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: const CircleBorder(),
              backgroundColor: const Color(0xFF0869D8),
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFF0869D8),
              disabledForegroundColor: Colors.white,
            ),
            onPressed: disabled ? null : onSend,
            icon: sending
                ? const BetaActivityIndicator(color: Colors.white, radius: 10)
                : const Icon(CupertinoIcons.arrow_up, size: 24),
          ),
        ),
      ],
    ),
  );
}

class ChatAttachmentAction {
  const ChatAttachmentAction(this.label, this.icon, this.onPressed);
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
}

/// Equal-width attachment shortcuts stay separate from the editable capsule.
/// Only supported actions are supplied; this widget never invents capabilities.
class ChatAttachmentPanel extends StatelessWidget {
  const ChatAttachmentPanel({required this.actions, super.key});
  final List<ChatAttachmentAction> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final action in actions)
          Expanded(
            child: TextButton(
              onPressed: action.onPressed,
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(action.icon, size: 26),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    action.label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
