/// The official invitation link identifies the room and its host. Chat uses
/// the same parser as room joining when labeling an outgoing invitation.
class NeteaseTogetherInvitation {
  const NeteaseTogetherInvitation(this.room, this.inviter, [this.songId = '']);
  final String room, inviter, songId;

  static NeteaseTogetherInvitation? parse(String text) {
    final match = RegExp(
      r'https://st\.music\.163\.com/listen-together/share/\?[^\s]+',
    ).firstMatch(text);
    final uri = Uri.tryParse(match?.group(0) ?? text.trim());
    if (uri?.scheme != 'https' ||
        uri?.userInfo.isNotEmpty == true ||
        uri?.host != 'st.music.163.com' ||
        uri?.path != '/listen-together/share/') {
      return null;
    }
    final room = uri!.queryParameters['roomId'] ?? '';
    final inviter = uri.queryParameters['inviterId'] ?? '';
    if (!RegExp(r'^[\w-]+$').hasMatch(room) ||
        !RegExp(r'^\d+$').hasMatch(inviter)) {
      return null;
    }
    return NeteaseTogetherInvitation(
      room,
      inviter,
      uri.queryParameters['songId'] ?? '',
    );
  }
}
