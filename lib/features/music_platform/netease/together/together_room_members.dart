import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../messages/netease_messages_page.dart';
import '../messages/netease_messages_repository.dart';
import '../../../themes/music_typography.dart';

/// The empty seat uses the same space as a joined friend's avatar and name.
/// Room updates can fill that seat without changing the card's visual order.
class TogetherRoomMembers extends StatelessWidget {
  const TogetherRoomMembers({required this.self, this.peer, super.key});
  final NeteasePerson self;
  final NeteasePerson? peer;

  @override
  Widget build(BuildContext context) {
    final friend = peer;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      key: const ValueKey('together-room-members'),
      label: friend == null
          ? '${self.name}，等待朋友加入'
          : '${self.name}，${friend.name}，正在一起听',
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _seat(
                self.name,
                _portrait(context, self, 'self'),
                scheme.onSurface,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: 1,
                height: 36,
                child: ColoredBox(color: scheme.outlineVariant),
              ),
            ),
            Expanded(
              child: _seat(
                friend?.name ?? '等待朋友加入',
                friend != null
                    ? _portrait(context, friend, 'peer')
                    : Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.outline),
                        ),
                        child: Icon(
                          CupertinoIcons.person,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                friend == null ? scheme.onSurfaceVariant : scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _seat(String name, Widget portrait, Color color) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 5),
    child: Column(
      children: [
        portrait,
        const SizedBox(height: 5),
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: MusicTypography.footnote.copyWith(color: color),
        ),
      ],
    ),
  );

  Widget _portrait(BuildContext context, NeteasePerson person, String role) =>
      Container(
        key: ValueKey('together-room-$role-avatar'),
        width: 52,
        height: 52,
        padding: const EdgeInsets.all(1.2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).colorScheme.surfaceContainerLow,
        ),
        child: NeteasePersonAvatar(person, size: 49.6),
      );
}
