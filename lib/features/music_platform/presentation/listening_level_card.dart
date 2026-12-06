import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../themes/music_typography.dart';
import 'platform_avatar.dart';

const kugouLevelAccent = Color(0xFF095EBC);
const neteaseLevelAccent = Color(0xFFB92146);

Color listeningLevelInk(BuildContext context, Color accent) =>
    Theme.of(context).brightness == Brightness.dark
    ? Color.lerp(accent, Colors.white, .53)!
    : accent;

class ListeningLevelIdentity extends StatelessWidget {
  const ListeningLevelIdentity({
    required this.name,
    required this.avatar,
    required this.platform,
    super.key,
  });

  final String name, avatar, platform;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        PlatformAvatar(url: avatar, size: 44),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, maxLines: 2, style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(platform, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

/// A plain outline for secondary data, with platform color reserved for level.
class ListeningLevelSurface extends StatelessWidget {
  const ListeningLevelSurface({
    required this.child,
    this.accent,
    this.padding = const EdgeInsets.all(16),
    super.key,
  });

  final Color? accent;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = accent;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint == null ? scheme.surfaceContainerLowest : null,
        gradient: tint == null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(tint.withValues(alpha: .11), scheme.surface),
                  Color.alphaBlend(
                    tint.withValues(alpha: .035),
                    scheme.surface,
                  ),
                ],
              ),
        borderRadius: BorderRadius.circular(tint == null ? 16 : 22),
        border: Border.all(
          color: tint?.withValues(alpha: .2) ?? scheme.outlineVariant,
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Providers supply their own progress scale and requirements.
class ListeningLevelCard extends StatelessWidget {
  const ListeningLevelCard({
    required this.level,
    required this.accent,
    this.nextLevel,
    this.progress,
    this.requirements = const [],
    super.key,
  });

  final int? level, nextLevel;
  final Color accent;
  final Widget? progress;
  final List<Widget> requirements;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = listeningLevelInk(context, accent);
    return ListeningLevelSurface(
      accent: accent,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('当前等级', style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 10,
            runSpacing: 8,
            children: [
              Text(
                level == null ? '等级暂未返回' : 'Lv.$level',
                style: theme.textTheme.headlineLarge?.copyWith(
                  color: ink,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  fontSize: level == null ? 23 : 50,
                  letterSpacing: -1.2,
                ),
              ),
              if (nextLevel case final int next)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: accent.withValues(alpha: .2)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    child: Text(
                      '下一级 Lv.$next',
                      style: theme.textTheme.labelMedium?.copyWith(color: ink),
                    ),
                  ),
                ),
            ],
          ),
          if (progress case final Widget rail) ...[
            const SizedBox(height: 18),
            rail,
          ],
          if (requirements.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: accent.withValues(alpha: .2)),
            const SizedBox(height: 12),
            ...requirements,
          ],
        ],
      ),
    );
  }
}

class ListeningLevelFact extends StatelessWidget {
  const ListeningLevelFact({
    required this.label,
    required this.value,
    super.key,
  });

  final String label, value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: MusicTypography.titleWeight,
            ),
          ),
        ),
      ],
    );
  }
}

class ListeningLevelMetrics extends StatelessWidget {
  const ListeningLevelMetrics({
    required this.entries,
    this.vertical = false,
    super.key,
  });

  final List<({String label, String value})> entries;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListeningLevelSurface(
      padding: EdgeInsets.zero,
      child: vertical
          ? Column(
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: ListeningLevelFact(
                      label: entry.label,
                      value: entry.value,
                    ),
                  ),
                ],
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final minimum = MediaQuery.textScalerOf(context).scale(14) > 21
                    ? 116
                    : 73;
                final columns = math.max(
                  1,
                  math.min(
                    math.min(entries.length, 4),
                    constraints.maxWidth ~/ minimum,
                  ),
                );
                final width = constraints.maxWidth / columns;
                return Wrap(
                  children: [
                    for (final (index, entry) in entries.indexed)
                      Container(
                        width: width,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          border: BorderDirectional(
                            start: index % columns == 0
                                ? BorderSide.none
                                : BorderSide(
                                    color: theme.colorScheme.outlineVariant,
                                  ),
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              entry.value,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              entry.label,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
