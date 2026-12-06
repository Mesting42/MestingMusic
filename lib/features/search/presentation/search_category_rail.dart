import 'package:flutter/material.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/music_typography.dart';

/// One rail for platform-specific search categories, with shared selection
/// appearance and independently scoped query state.
class SearchCategoryRail<T> extends StatelessWidget {
  const SearchCategoryRail({
    required this.kinds,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
    this.keyOf,
    super.key,
  });

  final List<T> kinds;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelected;
  final Key Function(T)? keyOf;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    final accent = BetaAppearance.accent(Theme.of(context).brightness);
    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            children: [
              for (final kind in kinds)
                Expanded(
                  child: Semantics(
                    selected: selected == kind,
                    button: true,
                    child: InkWell(
                      key: keyOf?.call(kind),
                      onTap: () => onSelected(kind),
                      child: Column(
                        children: [
                          SizedBox(
                            height: 48,
                            child: Center(
                              child: Text(
                                labelOf(kind),
                                style: TextStyle(
                                  fontSize: MusicTypography.subheadlineSize,
                                  fontWeight: MusicTypography.bodyWeight,
                                  color: selected == kind
                                      ? accent
                                      : ink.withValues(alpha: .8),
                                ),
                              ),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            height: 3,
                            width: selected == kind ? 28 : 0,
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, thickness: .5),
      ],
    );
  }
}
