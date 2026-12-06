import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../themes/personal_decorations.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/round_avatar_frame.dart';
import '../../../shared/widgets/artwork_loading_motion.dart';

class PlatformAvatar extends StatefulWidget {
  const PlatformAvatar({
    required this.url,
    this.fallbackUrl = '',
    this.alternativeUrls = const [],
    this.size = 44,
    this.personal = false,
    this.owner,
    super.key,
  });
  final String url;
  final String fallbackUrl;
  final List<String> alternativeUrls;
  final double size;
  final bool personal;
  final String? owner;

  @override
  State<PlatformAvatar> createState() => _PlatformAvatarState();
}

class _PlatformAvatarState extends State<PlatformAvatar> {
  int _candidate = 0;

  @override
  void didUpdateWidget(covariant PlatformAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner != widget.owner ||
        oldWidget.url != widget.url ||
        oldWidget.fallbackUrl != widget.fallbackUrl ||
        !listEquals(oldWidget.alternativeUrls, widget.alternativeUrls)) {
      _candidate = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.url;
    final fallback = widget.fallbackUrl;
    final owner = widget.owner;
    final size = widget.size;
    final alternatives = widget.alternativeUrls;
    final candidates = {
      primary,
      ...alternatives,
      fallback,
    }.where((url) => url.isNotEmpty).toList();
    final candidate = _candidate;
    final url = candidates.isEmpty ? '' : candidates[candidate];
    final canFallback = candidate + 1 < candidates.length;
    final avatar = RoundAvatarFrame(
      size: size,
      child: url.isEmpty && owner != null
          ? ArtworkLoadingSlot(width: size, height: size, circular: true)
          : url.isEmpty
          ? ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Icon(Icons.person_outline),
            )
          : ArtworkImage(
              uri: url,
              width: size,
              height: size,
              // A single decode dimension preserves rectangular sources
              // before the Windows avatar crops them into its circle.
              decodeWidth: isWindowsDesktop ? size : null,
              circularLoading: true,
              frameOwner: owner,
              // Account identities stay separate even if the upstream uses
              // one avatar endpoint and changes only its signed query.
              persistentNetworkCacheKey: owner == null
                  ? null
                  : 'account-avatar-v1:$owner',
              onLoadFailure: canFallback
                  ? () {
                      // An older image can fail after an account switch.
                      if (!mounted ||
                          _candidate != candidate ||
                          widget.owner != owner ||
                          widget.url != primary ||
                          widget.fallbackUrl != fallback ||
                          !listEquals(widget.alternativeUrls, alternatives)) {
                        return;
                      }
                      setState(() => _candidate++);
                    }
                  : null,
            ),
    );
    return widget.personal ? PersonalAvatarDecoration(child: avatar) : avatar;
  }
}
