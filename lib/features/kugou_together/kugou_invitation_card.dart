import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music_platform/domain/platform_session.dart';
import '../music_platform/presentation/together_invitation_card.dart';
import 'kugou_friend_listen_controller.dart';
import 'kugou_friend_listen_page.dart';
import 'kugou_friend_listen_repository.dart';

/// The chat button joins once. Loading the optional cover never delays a tap.
class KugouInvitationCard extends ConsumerStatefulWidget {
  const KugouInvitationCard({
    required this.owner,
    required this.invitation,
    super.key,
  });

  final PlatformSession owner;
  final KugouFriendInvitation invitation;

  @override
  ConsumerState<KugouInvitationCard> createState() =>
      _KugouInvitationCardState();
}

class _KugouInvitationCardState extends ConsumerState<KugouInvitationCard> {
  late Future<KugouFriendInvitation> _preview = _load();
  bool _joining = false;

  Future<KugouFriendInvitation> _load() async {
    final invitation = widget.invitation;
    final repository = ref
        .read(kugouFriendListenControllerProvider)
        ?.repository;
    if (repository == null ||
        repository.owner.ownerId != widget.owner.ownerId) {
      return invitation;
    }
    return repository
        .invitationPreview(invitation)
        .timeout(const Duration(seconds: 5), onTimeout: () => invitation);
  }

  @override
  void didUpdateWidget(covariant KugouInvitationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner.ownerId != widget.owner.ownerId ||
        oldWidget.invitation.eventId != widget.invitation.eventId ||
        oldWidget.invitation.cover != widget.invitation.cover) {
      _preview = _load();
    }
  }

  Future<void> _join() async {
    if (_joining) return;
    setState(() => _joining = true);
    try {
      await joinKugouFriendInvitation(
        context,
        ref,
        widget.owner,
        widget.invitation,
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<KugouFriendInvitation>(
    future: _preview,
    builder: (context, snapshot) {
      final invite = snapshot.data ?? widget.invitation;
      return TogetherInvitationCard(
        title: invite.song,
        artist: invite.artist,
        cover: invite.cover,
        // Unknown historical songs retain their artwork slot without guessing.
        showEmptyCover: true,
        actionLabel: _joining ? '正在加入' : '加入一起听',
        onJoin: _joining || invite.inviter.id == widget.owner.userId
            ? null
            : _join,
      );
    },
  );
}
