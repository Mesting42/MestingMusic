import 'package:flutter/material.dart';

import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/desktop_back_shortcuts.dart';

/// Presentation shared by desktop detail routes and pages opened from a dialog.
/// The page still owns its navigation, scroll view, and data state.
class DesktopPageFrame extends StatelessWidget {
  const DesktopPageFrame({
    required this.title,
    required this.child,
    this.subtitle = '',
    this.actions = const [],
    this.backgroundColor,
    this.maxWidth = 1280,
    this.showHeader = true,
    this.pageKey,
    super.key,
  });

  final String title, subtitle;
  final List<Widget> actions;
  final Widget child;
  final Color? backgroundColor;
  final double maxWidth;
  final bool showHeader;
  final Key? pageKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = Scaffold(
      key: pageKey,
      backgroundColor: backgroundColor ?? theme.colorScheme.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showHeader) _buildHeader(context),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
    // The main shell already routes Escape to its open lyrics or queue panel.
    if (context.findAncestorWidgetOfExactType<DesktopBackShortcuts>() != null) {
      return frame;
    }
    void back() => Navigator.maybeOf(context)?.maybePop();
    return DesktopBackShortcuts(onBack: back, onEscape: back, child: frame);
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final navigator = Navigator.maybeOf(context);
    final showBack =
        (navigator?.canPop() ?? false) &&
        !DesktopShellBack.isVisibleOf(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          semanticsLabel: title,
          style: theme.textTheme.headlineSmall,
        ),
        if (subtitle.isNotEmpty)
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
    final toolbar = OverflowBar(
      spacing: 8,
      overflowSpacing: 6,
      alignment: MainAxisAlignment.end,
      overflowAlignment: OverflowBarAlignment.end,
      children: actions,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final narrow = bounds.maxWidth < 560;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 12, 20, 12),
              child: Row(
                children: [
                  if (showBack) ...[
                    BetaGlassBackButton(
                      compact: true,
                      onPressed: () => navigator!.maybePop(),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(child: Semantics(header: true, child: heading)),
                  if (!narrow && actions.isNotEmpty) ...[
                    const SizedBox(width: 16),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: bounds.maxWidth * .45,
                      ),
                      child: toolbar,
                    ),
                  ],
                ],
              ),
            ),
            if (narrow && actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: toolbar,
              ),
            const Divider(height: 1),
          ],
        );
      },
    );
  }
}
