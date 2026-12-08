import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/artwork_image.dart';
import 'platform_avatar.dart';

/// A private message and a foreground banner share the cover and action
/// styling, while each surface keeps the layout appropriate to its context.
class TogetherInvitationCard extends StatelessWidget {
  const TogetherInvitationCard({
    required this.title,
    required this.cover,
    this.artist = '',
    this.onJoin,
    this.actionLabel = '加入一起听',
    this.showEmptyCover = true,
    super.key,
  });

  final String title, cover, artist, actionLabel;
  final bool showEmptyCover;
  final VoidCallback? onJoin;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 360),
    child: _InvitationSurface(
      cover: cover,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _InvitationCaption('一起听邀请'),
                  const SizedBox(height: 6),
                  _InvitationTitle(title.isEmpty ? '好友一起听' : title),
                  if (artist.isNotEmpty) _InvitationDetail(artist),
                  if (onJoin != null) ...[
                    const SizedBox(height: 3),
                    _InvitationButton(label: actionLabel, onPressed: onJoin!),
                  ],
                ],
              ),
            ),
            if (cover.isNotEmpty || showEmptyCover) ...[
              const SizedBox(width: 10),
              _InvitationCover(cover: cover, size: 66),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Rendered in the root overlay. Its bounds leave the screen underneath
/// interactive and the close action dismisses only this presentation.
class TogetherInvitationBanner extends StatelessWidget {
  const TogetherInvitationBanner({
    required this.platform,
    required this.title,
    required this.song,
    required this.cover,
    required this.onClose,
    required this.onJoin,
    this.artist = '',
    this.inviterAvatar,
    super.key,
  });

  final String platform, title, song, cover, artist;
  final String? inviterAvatar;
  final VoidCallback onClose, onJoin;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    child: inviterAvatar == null
        ? _compact(context)
        : _mobile(context, inviterAvatar!),
  );

  Widget _mobile(BuildContext context, String avatar) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 9,
          children: [
            PlatformAvatar(url: avatar, size: 52),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (song.isNotEmpty)
              Text(song, maxLines: 1, overflow: TextOverflow.ellipsis),
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onClose,
                    child: const Text('拒绝'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: onJoin,
                    child: const Text('接受'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _compact(BuildContext context) => _InvitationSurface(
    cover: cover,
    floating: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 9, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _InvitationCaption(platform)),
              IconButton(
                onPressed: onClose,
                tooltip: '关闭邀请提示',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(CupertinoIcons.xmark, size: 17),
              ),
            ],
          ),
          Row(
            children: [
              _InvitationCover(cover: cover, size: 46),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _InvitationTitle(title),
                    if (song.isNotEmpty) _InvitationDetail(song),
                    if (artist.isNotEmpty) _InvitationDetail(artist),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              _InvitationButton(label: '加入', onPressed: onJoin, filled: true),
            ],
          ),
        ],
      ),
    ),
  );
}

class _InvitationSurface extends StatelessWidget {
  const _InvitationSurface({
    required this.cover,
    required this.child,
    this.floating = false,
  });

  final String cover;
  final Widget child;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(floating ? 22 : 18);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: floating
            ? const [
                BoxShadow(
                  color: Color(0x44000000),
                  blurRadius: 22,
                  offset: Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xFF273044),
                child: cover.isEmpty
                    ? null
                    : ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 17,
                          sigmaY: 17,
                        ),
                        child: ArtworkImage(uri: cover, decodeWidth: 88),
                      ),
              ),
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xEC111419), Color(0xB31B1F29)],
                  ),
                ),
              ),
            ),
            Material(type: MaterialType.transparency, child: child),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: const Color(0x44FFFFFF)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvitationCover extends StatelessWidget {
  const _InvitationCover({required this.cover, required this.size});

  final String cover;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: SizedBox.square(
      dimension: size,
      child: cover.isEmpty
          ? const ColoredBox(
              color: Color(0x33FFFFFF),
              child: Icon(CupertinoIcons.music_note, color: Colors.white70),
            )
          : ArtworkImage(
              uri: cover,
              width: size,
              height: size,
              decodeWidth: 88,
            ),
    ),
  );
}

class _InvitationCaption extends StatelessWidget {
  const _InvitationCaption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(CupertinoIcons.headphones, size: 14, color: Colors.white70),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          text,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: Colors.white70),
        ),
      ),
    ],
  );
}

class _InvitationTitle extends StatelessWidget {
  const _InvitationTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(color: Colors.white),
  );
}

class _InvitationDetail extends StatelessWidget {
  const _InvitationDetail(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: Colors.white70),
  );
}

class _InvitationButton extends StatelessWidget {
  const _InvitationButton({
    required this.label,
    required this.onPressed,
    this.filled = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: filled ? const Color(0xFF191B20) : Colors.white,
      backgroundColor: filled
          ? const Color(0xFFF4F2F0)
          : const Color(0x33FFFFFF),
      minimumSize: const Size(50, 34),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}
