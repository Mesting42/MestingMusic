import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

enum KugouInviteShareTarget {
  wechat('微信好友', 'wechat'),
  qq('QQ好友', 'qq'),
  timeline('微信朋友圈', 'moment'),
  copy('复制链接', null);

  const KugouInviteShareTarget(this.label, this.artwork);

  final String label;
  final String? artwork;
}

class KugouFriendInviteActions extends StatelessWidget {
  const KugouFriendInviteActions({
    required this.active,
    required this.onSelect,
    super.key,
  });

  final KugouInviteShareTarget? active;
  final ValueChanged<KugouInviteShareTarget>? onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onSelect != null;
    // Four destinations share the same height when large text wraps a label.
    // The intrinsic pass is bounded to this small, fixed action rail.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          for (final target in KugouInviteShareTarget.values)
            Expanded(
              child: Material(
                color: colors.onSurface.withValues(alpha: .055),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: enabled ? () => onSelect?.call(target) : null,
                  child: Opacity(
                    opacity: enabled || active == target ? 1 : .58,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(2, 12, 2, 11),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox.square(
                            dimension: 25,
                            child: active == target
                                ? const CupertinoActivityIndicator(radius: 9)
                                : _InviteShareIcon(target.artwork),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            target.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InviteShareIcon extends StatelessWidget {
  const _InviteShareIcon(this.artwork);

  final String? artwork;

  @override
  Widget build(BuildContext context) {
    final name = artwork;
    return name == null
        ? const Icon(CupertinoIcons.link, size: 23)
        : Image.asset(
            'assets/images/kugou-together/invite_$name.png',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          );
  }
}
