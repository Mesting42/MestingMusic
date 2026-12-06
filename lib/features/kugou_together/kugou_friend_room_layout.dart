import 'package:flutter/material.dart';

/// The listening stage and transport dock share one fixed viewport. The stage
/// distributes its remaining height to artwork; lyric changes never create a
/// page scroll surface or move the transport controls below the screen.
class KugouFriendRoomLayout extends StatelessWidget {
  const KugouFriendRoomLayout({
    required this.content,
    required this.playbackDock,
    super.key,
  });
  final Widget content, playbackDock;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(child: content),
      SafeArea(top: false, child: playbackDock),
    ],
  );
}
