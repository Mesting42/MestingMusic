import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../messages/netease_messages_page.dart';
import '../messages/netease_messages_repository.dart';
import 'netease_together_controller.dart';
import '../../../themes/music_typography.dart';

Future<void> requestTogetherLocation(
  BuildContext context,
  NeteaseTogetherController controller,
) async {
  final accepted = await showCupertinoDialog<bool>(
    context: context,
    builder: (c) => CupertinoAlertDialog(
      title: const Text('开启位置查看距离', style: MusicTypography.titleEmphasis),
      content: const Text(
        '本次位置会发送给网易云，用于计算你与房间好友的距离。只在你主动操作时获取，不在后台持续定位。双方开启后才能显示距离，可随时在房间面板关闭共享。',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('暂不开启', style: MusicTypography.regularText),
        ),
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('开启位置', style: MusicTypography.regularText),
        ),
      ],
    ),
  );
  if (accepted == true && context.mounted) await controller.enableLocation();
}

/// Only the room island listens to room changes. Its small duration label owns
/// its clock; artwork, shader surfaces and transport never rebuild on a tick.
class NeteaseTogetherPlayerHeader extends ConsumerStatefulWidget {
  const NeteaseTogetherPlayerHeader({
    required this.onManage,
    this.foreground = Colors.white,
    super.key,
  });
  final VoidCallback onManage;
  final Color foreground;
  @override
  ConsumerState<NeteaseTogetherPlayerHeader> createState() =>
      _TogetherHeaderState();
}

class _TogetherHeaderState extends ConsumerState<NeteaseTogetherPlayerHeader> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(neteaseTogetherControllerProvider, (previous, next) {
      if (next != null) Future.microtask(next.restore);
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(neteaseTogetherControllerProvider);
    if (controller == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.active) return const SizedBox.shrink();
        final self =
            controller.members
                .where((p) => p.id == controller.self.id)
                .firstOrNull ??
            controller.self;
        final peer = controller.peers.firstOrNull;
        final distance = TextButton.icon(
          key: const ValueKey('together-distance-action'),
          onPressed: controller.locating
              ? null
              : controller.locationEnabled
              ? widget.onManage
              : () => requestTogetherLocation(context, controller),
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white70,
            backgroundColor: const Color(0x52081018),
            minimumSize: const Size(48, 34),
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          icon: const Icon(CupertinoIcons.location_solid, size: 13),
          label: Text(
            controller.locating
                ? '定位中…'
                : controller.locationEnabled
                ? controller.distance.label
                : '查看距离',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: MusicTypography.footnoteSize),
          ),
        );
        final portraits = Semantics(
          button: true,
          label: peer == null ? '一起听，等待朋友加入，管理房间' : '与${peer.name}一起听，管理房间',
          child: InkResponse(
            onTap: widget.onManage,
            radius: 54,
            child: SizedBox(
              key: const ValueKey('together-centered-avatars'),
              width: 104,
              height: 58,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(left: 0, child: _Portrait(person: self)),
                  Positioned(right: 0, child: _Portrait(person: peer)),
                ],
              ),
            ),
          ),
        );
        return Padding(
          key: const ValueKey('player-together-header'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: LayoutBuilder(
            builder: (context, bounds) {
              // Give distance its own side column. A longer label must never
              // shift either portrait or obscure the record and its tonearm.
              final sideWidth = (bounds.maxWidth - 104) / 2 - 6;
              final side =
                  sideWidth >= 90 &&
                  MediaQuery.textScalerOf(context).scale(13) < 17;
              // Move the centered pairing up while keeping the distance
              // control and the record stage in their current layout slots.
              const pairingOffset = Offset(0, -8);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 58,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Transform.translate(
                          offset: pairingOffset,
                          child: portraits,
                        ),
                        if (side)
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: sideWidth),
                              child: distance,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Transform.translate(
                    offset: pairingOffset,
                    child: peer == null || controller.error != null
                        ? Text(
                            peer == null ? '等待朋友加入' : '连接暂时中断，正在重连',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: widget.foreground,
                              fontSize: MusicTypography.footnoteSize,
                            ),
                          )
                        : _TogetherElapsed(
                            controller: controller,
                            foreground: widget.foreground,
                          ),
                  ),
                  if (!side) distance,
                  if (controller.presenceNotice != null)
                    Text(
                      controller.presenceNotice!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: widget.foreground,
                        fontSize: MusicTypography.captionSize,
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _Portrait extends StatelessWidget {
  const _Portrait({this.person});
  final NeteasePerson? person;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Theme.of(context).colorScheme.surface,
    ),
    child: person == null
        ? const SizedBox.square(
            dimension: 52,
            child: Icon(
              CupertinoIcons.person_add,
              color: Colors.white70,
              size: 25,
            ),
          )
        : NeteasePersonAvatar(person!, size: 52),
  );
}

class _TogetherElapsed extends StatefulWidget {
  const _TogetherElapsed({required this.controller, required this.foreground});
  final NeteaseTogetherController controller;
  final Color foreground;
  @override
  State<_TogetherElapsed> createState() => _TogetherElapsedState();
}

class _TogetherElapsedState extends State<_TogetherElapsed> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      widget.controller.togetherDurationLabel,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: MusicTypography.subheadlineSize,
        color: widget.foreground,
      ),
    );
  }
}
