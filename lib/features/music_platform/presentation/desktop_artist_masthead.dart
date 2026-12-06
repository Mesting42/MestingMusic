import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/windows/desktop_glass.dart';
import '../../../shared/widgets/artwork_image.dart';

/// Keeps a square portrait and the artist's existing actions in one header.
/// The page that owns the artist session supplies the content and callbacks.
class DesktopArtistMasthead extends StatelessWidget {
  const DesktopArtistMasthead({
    required this.name,
    required this.portrait,
    required this.subtitle,
    required this.biography,
    required this.actions,
    super.key,
  });

  final String name, portrait, subtitle, biography;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final navigator = Navigator.maybeOf(context);
    final router = GoRouter.maybeOf(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final stacked = bounds.maxWidth < 450;
        final size = (bounds.maxWidth * .27).clamp(136.0, 234.0);
        final artwork = ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: ArtworkImage(uri: portrait, width: size, height: size),
        );
        final identity = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                name,
                style:
                    (stacked
                            ? theme.textTheme.headlineMedium
                            : theme.textTheme.displaySmall)
                        ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  subtitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (biography.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 530),
                  child: Text(
                    biography,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 15),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (navigator?.canPop() == true || router != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (navigator?.canPop() == true)
                      DesktopGlass(
                        radius: 19,
                        edgeHighlight: true,
                        child: IconButton(
                          tooltip: '返回',
                          onPressed: navigator!.maybePop,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    if (router != null)
                      DesktopGlass(
                        radius: 19,
                        edgeHighlight: true,
                        child: TextButton.icon(
                          onPressed: () => router.push('/music/search'),
                          icon: const Icon(Icons.search_rounded, size: 19),
                          label: Text(stacked ? '搜索' : '搜索歌曲、歌手或专辑'),
                        ),
                      ),
                  ],
                ),
              ),
            if (stacked) ...[
              artwork,
              const SizedBox(height: 15),
              identity,
            ] else
              Row(
                children: [
                  artwork,
                  const SizedBox(width: 30),
                  Expanded(child: identity),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Inline sections and secondary routes use one compact navigation row.
class DesktopArtistSections extends StatelessWidget {
  const DesktopArtistSections({
    required this.selected,
    required this.sections,
    super.key,
  });

  final String selected;
  final Map<String, VoidCallback> sections;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 14,
          children: [
            for (final section in sections.entries)
              Semantics(
                selected: section.key == selected,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: section.key == selected
                            ? scheme.primary
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: TextButton(
                    onPressed: section.value,
                    style: TextButton.styleFrom(
                      foregroundColor: section.key == selected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    child: Text(section.key),
                  ),
                ),
              ),
          ],
        ),
        const Divider(height: 1),
      ],
    );
  }
}
