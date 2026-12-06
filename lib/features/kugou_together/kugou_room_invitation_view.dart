import 'package:flutter/material.dart';

import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/beta_glass_popover.dart';
import '../music_platform/presentation/platform_avatar.dart';

/// Keeps the pending invitation separate from the joined-room atmosphere art.
class KugouWaitingPair extends StatelessWidget {
  const KugouWaitingPair({
    required this.selfAvatar,
    required this.friendAvatar,
    required this.avatarSize,
    this.onFriend,
    this.waiting = true,
    super.key,
  });

  final String selfAvatar, friendAvatar;
  final double avatarSize;
  final VoidCallback? onFriend;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    Widget portrait(String url, {required bool pending}) {
      final image = PlatformAvatar(url: url, size: avatarSize);
      return Semantics(
        key: ValueKey(pending ? 'kugou-waiting-friend' : 'kugou-waiting-self'),
        label: pending ? (waiting ? '邀请的好友' : '好友头像') : '我的头像',
        button: pending && onFriend != null,
        child: GestureDetector(
          onTap: pending ? onFriend : null,
          child: ClipOval(
            child: pending && waiting
                ? Opacity(
                    opacity: .64,
                    child: ColorFiltered(
                      colorFilter: const ColorFilter.mode(
                        Colors.grey,
                        BlendMode.saturation,
                      ),
                      child: image,
                    ),
                  )
                : image,
          ),
        ),
      );
    }

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            const CustomPaint(size: Size(13, 34), painter: _EarbudPainter()),
            portrait(selfAvatar, pending: false),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: _InvitationWave(),
            ),
            portrait(friendAvatar, pending: true),
            const CustomPaint(
              size: Size(13, 34),
              painter: _EarbudPainter(right: true),
            ),
          ],
        ),
      ),
    );
  }
}

/// A mirrored cord and bud sit outside each portrait's circle.
class _EarbudPainter extends CustomPainter {
  const _EarbudPainter({this.right = false});
  final bool right;

  @override
  void paint(Canvas canvas, Size size) {
    if (right) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.drawPath(
      Path()
        ..moveTo(7, 12)
        ..quadraticBezierTo(1, 23, 11, 33),
      Paint()
        ..color = Colors.white38
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );
    final bud = Paint()..color = Colors.white;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 3, 8, 11),
        const Radius.circular(4),
      ),
      bud,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 8, 3, 11),
        const Radius.circular(1.5),
      ),
      bud,
    );
  }

  @override
  bool shouldRepaint(_EarbudPainter oldDelegate) => oldDelegate.right != right;
}

/// This waveform indicates an invitation, independent of the song clock.
class _InvitationWave extends StatefulWidget {
  const _InvitationWave();

  @override
  State<_InvitationWave> createState() => _InvitationWaveState();
}

class _InvitationWaveState extends State<_InvitationWave>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (animate && !_phase.isAnimating) _phase.repeat();
    if (!animate && _phase.isAnimating) _phase.stop();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('kugou-waiting-wave'),
    size: const Size(31, 22),
    painter: _InvitationWavePainter(
      _phase,
      MediaQuery.disableAnimationsOf(context),
    ),
  );

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }
}

class _InvitationWavePainter extends CustomPainter {
  _InvitationWavePainter(this.phase, this.reduced) : super(repaint: phase);

  final Animation<double> phase;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final x = reduced ? size.width / 2 : (phase.value * 1.8 - .4) * size.width;
    final wave = Path()
      ..moveTo(1, 11)
      ..lineTo(8, 11)
      ..lineTo(12, 4)
      ..lineTo(17, 18)
      ..lineTo(21, 11)
      ..lineTo(30, 11);
    canvas.drawPath(
      wave,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = const LinearGradient(
          colors: [Colors.white38, Colors.white, Colors.white38],
        ).createShader(Rect.fromLTRB(x - 9, 0, x + 9, size.height)),
    );
  }

  @override
  bool shouldRepaint(_InvitationWavePainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.reduced != reduced;
}

/// Chat and atmosphere use the same capsule and neutral artwork ink.
class KugouRoomAction extends StatelessWidget {
  const KugouRoomAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  final Widget icon, label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => BetaGlassButton(
    height: 44,
    horizontalPadding: 12,
    borderRadius: 22,
    overArtwork: true,
    castShadow: false,
    onPressed: onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconTheme.merge(data: const IconThemeData(size: 18), child: icon),
        const SizedBox(width: 6),
        Flexible(child: label),
      ],
    ),
  );
}

/// A caller still confirms the same room is current before leaving it.
Future<bool?> showKugouRoomExitDialog(
  BuildContext context, {
  required bool reportable,
}) => showBetaGlassDialog<bool>(
  context: context,
  builder: (dialog) {
    final theme = Theme.of(dialog);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: BetaGlassMenuSurface(
          radius: 22,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.logout_rounded, size: 24),
                const SizedBox(height: 10),
                Text(
                  reportable ? '结束一起听？' : '退出一起听？',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  reportable ? '结束后可以查看本次一起听记录。' : '将结束本次等待，并恢复普通播放。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => Navigator.of(dialog).pop(false),
                      child: Text(reportable ? '继续一起听' : '继续等待'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffb93239),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(dialog).pop(true),
                      child: Text(reportable ? '结束并查看记录' : '退出一起听'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  },
);
