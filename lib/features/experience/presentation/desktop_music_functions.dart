part of 'music_functions_page.dart';

/// The Windows layout groups the same launch actions as the compact grid.
/// Only the first two listening actions receive a featured card.
class _DesktopMusicFunctions extends StatelessWidget {
  const _DesktopMusicFunctions({
    required this.listening,
    required this.common,
    required this.discovery,
    required this.guest,
  });

  final List<_FunctionEntry> listening, common, discovery;
  final bool guest;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: LayoutBuilder(
      builder: (context, area) {
        final width = area.maxWidth;
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final paired = width >= 505 * textScale.clamp(1, 1.4);
        final split = width >= 700 * textScale.clamp(1, 1.3);
        final cards = [
          _DesktopFunctionCard(entry: listening[0], guest: guest),
          _DesktopFunctionCard(entry: listening[1], guest: guest, warm: true),
        ];
        final listen = _DesktopFunctionPanel(
          title: '听歌',
          entries: listening.sublist(2),
          guest: guest,
          minHeight: split ? 235 : 0,
        );
        final find = _DesktopFunctionPanel(
          title: '找音乐',
          entries: discovery,
          guest: guest,
          minHeight: split ? 235 : 0,
          columns: split || width >= 420 * textScale.clamp(1, 1.4) ? 2 : 1,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (paired)
              Row(
                spacing: 16,
                children: [for (final card in cards) Expanded(child: card)],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: cards,
              ),
            Padding(
              padding: const EdgeInsets.only(top: 23, bottom: 12),
              child: Text('常用', style: _desktopFunctionHeading(context)),
            ),
            _DesktopFunctionPanel(
              entries: common,
              guest: guest,
              shortcutStrip: width >= 390 * textScale.clamp(1, 1.4),
            ),
            const SizedBox(height: 20),
            if (split)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Expanded(flex: 5, child: listen),
                  Expanded(flex: 7, child: find),
                ],
              )
            else ...[
              listen,
              const SizedBox(height: 14),
              find,
            ],
          ],
        );
      },
    ),
  );
}

TextStyle _desktopFunctionHeading(BuildContext context) =>
    DesktopMusicTypography.sectionTitle.copyWith(
      color: context.musicThemeTokens.textPrimary,
    );

/// The whole gradient card remains an action. The radio and calendar forms
/// are decorative and the title carries the accessible name.
class _DesktopFunctionCard extends StatelessWidget {
  const _DesktopFunctionCard({
    required this.entry,
    required this.guest,
    this.warm = false,
  });

  final _FunctionEntry entry;
  final bool guest, warm;

  @override
  Widget build(BuildContext context) {
    final needsLogin = guest && entry.loginRequired;
    final accent = warm ? const Color(0xffff5279) : const Color(0xff43b9ff);
    final palette = warm
        ? const [Color(0xff59162b), Color(0xff200f18), Color(0xff170f15)]
        : const [Color(0xff122d51), Color(0xff111d2e), Color(0xff0f1520)];
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Material(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: palette,
          ),
        ),
        child: Semantics(
          button: true,
          enabled: !needsLogin,
          child: InkWell(
            key: ValueKey('function-${entry.title}'),
            onTap: needsLogin ? null : entry.open,
            mouseCursor: needsLogin ? SystemMouseCursors.basic : null,
            focusColor: Colors.white.withValues(alpha: .13),
            hoverColor: Colors.white.withValues(alpha: .07),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 140 + 18 * (scale - 1).clamp(0, 2),
              ),
              child: Stack(
                children: [
                  PositionedDirectional(
                    top: -40,
                    end: -70,
                    width: 260,
                    height: 260,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              accent.withValues(alpha: .22),
                              accent.withValues(alpha: 0),
                            ],
                          ),
                          border: Border.all(
                            color: accent.withValues(alpha: .13),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    top: 0,
                    bottom: 0,
                    end: 24,
                    child: ExcludeSemantics(
                      child: Icon(entry.icon, color: accent, size: 64),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 140),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          24,
                          16,
                          99,
                          16,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 5,
                          children: [
                            Text(
                              entry.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                height: 1.15,
                              ),
                            ),
                            if (needsLogin)
                              const Text(
                                '请先登录',
                                style: TextStyle(color: Colors.white70),
                              ),
                          ],
                        ),
                      ),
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

/// The same compact rows become a horizontal shortcut strip or navigation
/// panel while each entry retains its own login state and destination.
class _DesktopFunctionPanel extends StatelessWidget {
  const _DesktopFunctionPanel({
    required this.entries,
    required this.guest,
    this.title,
    this.columns = 1,
    this.shortcutStrip = false,
    this.minHeight = 0,
  });

  final List<_FunctionEntry> entries;
  final bool guest, shortcutStrip;
  final String? title;
  final int columns;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dividerColor = colors.outlineVariant.withValues(alpha: .65);
    Widget column(int start) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = start; i < entries.length; i += columns) ...[
          if (i != start) Divider(height: 1, color: dividerColor),
          _DesktopFunctionLink(entry: entries[i], guest: guest),
        ],
      ],
    );
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: shortcutStrip
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 2)
              : const EdgeInsets.fromLTRB(14, 11, 14, 10),
          child: shortcutStrip
              ? Row(
                  children: [
                    for (var i = 0; i < entries.length; i++) ...[
                      if (i > 0)
                        SizedBox(
                          height: 26,
                          child: VerticalDivider(width: 1, color: dividerColor),
                        ),
                      Expanded(
                        child: _DesktopFunctionLink(
                          entry: entries[i],
                          guest: guest,
                          shortcut: true,
                        ),
                      ),
                    ],
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (title case final label?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 2, 2, 5),
                        child: Text(
                          label,
                          style: _desktopFunctionHeading(context),
                        ),
                      ),
                    if (columns == 1)
                      column(0)
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 14,
                        children: [
                          Expanded(child: column(0)),
                          SizedBox(
                            height: minHeight == 0 ? 0 : 125,
                            child: VerticalDivider(
                              width: 1,
                              color: dividerColor,
                            ),
                          ),
                          Expanded(child: column(1)),
                        ],
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _DesktopFunctionLink extends StatelessWidget {
  const _DesktopFunctionLink({
    required this.entry,
    required this.guest,
    this.shortcut = false,
  });

  final _FunctionEntry entry;
  final bool guest, shortcut;

  @override
  Widget build(BuildContext context) {
    final needsLogin = guest && entry.loginRequired;
    final tokens = context.musicThemeTokens;
    return Semantics(
      button: true,
      enabled: !needsLogin,
      child: InkWell(
        key: ValueKey('function-${entry.title}'),
        borderRadius: BorderRadius.circular(8),
        onTap: needsLogin ? null : entry.open,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: shortcut ? 56 : 43),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: shortcut ? 12 : 5,
              vertical: 6,
            ),
            child: Row(
              spacing: 10,
              children: [
                Icon(
                  entry.icon,
                  size: shortcut ? 25 : 22,
                  color: BetaAppearance.desktopFeatureIcon(context, entry.icon),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.title,
                        style: DesktopMusicTypography.trackTitle.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (needsLogin)
                        Text(
                          '请先登录',
                          style: DesktopMusicTypography.detail.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!shortcut && !needsLogin)
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 15,
                    color: tokens.textSecondary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
