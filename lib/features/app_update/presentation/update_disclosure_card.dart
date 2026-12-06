import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';

/// A section title stays available while its optional body scrolls.
class UpdateDisclosureCard extends StatelessWidget {
  const UpdateDisclosureCard({
    required this.title,
    required this.radius,
    required this.fillOpacity,
    required this.titleKey,
    this.onToggle,
    this.body,
    this.scrollController,
    this.scrollKey,
    super.key,
  });

  final Widget title;
  final double radius, fillOpacity;
  final Key titleKey;
  final VoidCallback? onToggle;
  final Widget? body;
  final ScrollController? scrollController;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final corners = BorderRadius.circular(radius);
    final details = body;
    final controller = scrollController;
    final scroll = details == null || controller == null
        ? null
        : SingleChildScrollView(
            key: scrollKey,
            controller: controller,
            primary: false,
            child: details,
          );
    final heading = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(child: title),
            if (onToggle != null) ...[
              const SizedBox(width: 10),
              AnimatedRotation(
                turns: details != null ? .5 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: Icon(
                  CupertinoIcons.chevron_down,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: fillOpacity),
        borderRadius: corners,
        border: Border.all(color: scheme.onSurface.withValues(alpha: .07)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onToggle == null)
            KeyedSubtree(key: titleKey, child: heading)
          else
            Semantics(
              button: true,
              expanded: details != null,
              child: InkWell(
                key: titleKey,
                onTap: onToggle,
                borderRadius: corners,
                child: heading,
              ),
            ),
          if (details != null)
            if (scroll == null)
              details
            else
              Flexible(
                child: isWindowsDesktop
                    ? scroll
                    : Scrollbar(
                        controller: controller,
                        radius: const Radius.circular(3),
                        thickness: 3,
                        child: scroll,
                      ),
              ),
        ],
      ),
    );
  }
}
