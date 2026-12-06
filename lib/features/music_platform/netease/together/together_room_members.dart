import '../../../../shared/widgets/playback_rhythm_glyph.dart';
import 'package:flutter/material.dart';
import 'netease_together_controller.dart';

import '../messages/netease_messages_page.dart';
import '../messages/netease_messages_repository.dart';
import '../../../themes/music_typography.dart';

/// The two portraits occupy the dock's normal album-cover slot.
class TogetherAvatarPair extends StatelessWidget {
  const TogetherAvatarPair({
    required this.self,
    required this.peer,
    required this.size,
    super.key,
  });

  final NeteasePerson self, peer;
  final double size;

  @override
  Widget build(BuildContext context) {
    final stroke = Theme.of(context).colorScheme.surfaceContainerLow;
    Widget portrait(NeteasePerson person) => DecoratedBox(
      decoration: BoxDecoration(color: stroke, shape: BoxShape.circle),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: NeteasePersonAvatar(person, size: size - 2),
      ),
    );
    return Semantics(
      label: '与${peer.name}一起听',
      child: ExcludeSemantics(
        child: SizedBox(
          width: size * 1.52,
          height: size,
          child: Stack(
            children: [
              Positioned(left: 0, child: portrait(peer)),
              Positioned(right: 0, child: portrait(self)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Playback surfaces share the portrait sizes and live membership indicator.
/// Presence updates stay local so they do not rebuild lyrics or transport.
class TogetherPlaybackPresence extends StatelessWidget {
  const TogetherPlaybackPresence({
    required this.controller,
    required this.size,
    super.key,
  });

  final NeteaseTogetherController controller;
  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final self =
          controller.members
              .where((member) => member.id == controller.self.id)
              .firstOrNull ??
          controller.self;
      final peer = controller.peers.firstOrNull;
      final surface = Theme.of(context).colorScheme.onSurface;
      return Row(
        spacing: 10,
        children: [
          if (peer == null)
            NeteasePersonAvatar(self, size: size)
          else
            TogetherAvatarPair(self: self, peer: peer, size: size),
          PlaybackRhythmGlyph(
            color: surface,
            size: 17,
            enabled: controller.active && peer != null,
          ),
          Flexible(
            child: Text(
              !controller.active
                  ? '一起听已结束'
                  : peer == null
                  ? '等待朋友加入'
                  : '正在一起听',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: surface, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    },
  );
}

/// One compact relationship row, using the capsule's overlapping circular
/// portraits. Text remains independent so long nicknames and large fonts wrap
/// without squeezing either avatar or losing a member's accessible identity.
class TogetherRoomMembers extends StatelessWidget {
  const TogetherRoomMembers({required this.self, this.peer, super.key});
  final NeteasePerson self;
  final NeteasePerson? peer;

  @override
  Widget build(BuildContext context) {
    const size = 52.0;
    final friend = peer;
    final names = friend == null ? self.name : '${self.name} · ${friend.name}';
    return Semantics(
      key: const ValueKey('together-room-members'),
      label: friend == null ? '$names，等待朋友加入' : '$names，正在一起听',
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: friend == null ? size : size * 1.45,
              height: size,
              child: Stack(
                children: [
                  Positioned(left: 0, child: _portrait(context, self, 'self')),
                  if (friend != null)
                    Positioned(
                      right: 0,
                      child: _portrait(context, friend, 'peer'),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                names,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: MusicTypography.calloutSize,
                  height: 1.45,
                  fontWeight: MusicTypography.bodyWeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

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
