part of 'netease_full_page.dart';

/// Preserve catalogue order across a three-column desktop grid and its
/// snapped-window layouts. Tile height can grow with user text scaling.
class _DesktopCategoryGrid extends StatelessWidget {
  const _DesktopCategoryGrid({required this.tiles});
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: LayoutBuilder(
      builder: (context, bounds) {
        const gap = 12.0;
        final minimum = 119 + MediaQuery.textScalerOf(context).scale(15) * 5;
        final columns = ((bounds.maxWidth + gap) / (minimum + gap))
            .floor()
            .clamp(1, 3);
        final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          key: const ValueKey('desktop-netease-category-grid'),
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tile in tiles) SizedBox(width: width, child: tile),
          ],
        );
      },
    ),
  );
}

class _DesktopCategoryTile extends StatelessWidget {
  const _DesktopCategoryTile({
    required this.title,
    required this.icon,
    required this.together,
    required this.onTap,
    super.key,
  });

  final String title;
  final IconData icon;
  final bool together;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = BetaAppearance.desktopFeatureIcon(context, icon);
    final surface = colors.surfaceContainerLow;
    return Material(
      color: together
          ? Color.alphaBlend(accent.withValues(alpha: .065), surface)
          : surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: together
              ? accent.withValues(alpha: .23)
              : colors.outlineVariant.withValues(alpha: .56),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 94),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                spacing: 13,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: SizedBox.square(
                      dimension: 46,
                      child: Icon(icon, size: 25, color: accent),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (onTap == null)
                          Text('请先登录', style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
