import 'package:flutter/material.dart';
import '../../themes/personal_decorations.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/artwork_loading_motion.dart';

class PlatformAvatar extends StatelessWidget {
  const PlatformAvatar({
    required this.url,
    this.size = 44,
    this.personal = false,
    this.owner,
    super.key,
  });
  final String url;
  final double size;
  final bool personal;
  final String? owner;
  @override
  Widget build(BuildContext context) {
    final avatar = ClipOval(
      child: SizedBox.square(
        dimension: size,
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
                circularLoading: true,
                frameOwner: owner,
                // Account identities stay separate even if the upstream uses
                // one avatar endpoint and changes only its signed query.
                persistentNetworkCacheKey: owner == null
                    ? null
                    : 'account-avatar-v1:$owner',
              ),
      ),
    );
    return personal ? PersonalAvatarDecoration(child: avatar) : avatar;
  }
}
