import 'package:flutter/material.dart';

import '../../../app/windows/desktop_window_chrome.dart';
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../music_platform/data/last_platform_login.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/presentation/platform_app_icon.dart';
import '../../music_platform/presentation/platform_avatar.dart';
import 'entry_glass.dart';

/// The desktop welcome surface only arranges entry actions. Consent and
/// credential restoration stay in the existing welcome controller.
class DesktopWelcomeView extends StatelessWidget {
  const DesktopWelcomeView({
    required this.last,
    required this.lastMenu,
    required this.busy,
    required this.restoring,
    required this.onPlatform,
    required this.onRestore,
    required this.onGuest,
    required this.consent,
    super.key,
  });

  final LastLoginInfo? last;
  final Widget? lastMenu;
  final bool busy;
  final bool restoring;
  final ValueChanged<MusicPlatform> onPlatform;
  final VoidCallback? onRestore;
  final VoidCallback onGuest;
  final Widget consent;

  static const accountActionHeight = 42.0;

  @override
  Widget build(BuildContext context) => DesktopTitleBarInset(
    child: LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth >= 780
            ? (bounds.maxWidth * .85).clamp(0.0, 1240.0)
            : (bounds.maxWidth - 32).clamp(0.0, 740.0);
        final wide =
            width >= 730 && MediaQuery.textScalerOf(context).scale(16) <= 23;
        final restore = last;
        final brand = restore == null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EntryGlassMark(
                    key: const ValueKey('welcome-glass-mark'),
                    size: wide ? 154 : 76,
                  ),
                  const SizedBox(height: 12),
                  EntryLoginHeading(
                    title: 'Mesting Music',
                    titleSize: wide ? 31 : 24,
                    centered: true,
                  ),
                ],
              )
            : _brandHeader(context);
        final platforms = _platformChoices(context);
        final footer = OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            minimumSize: const Size(112, 36),
          ),
          onPressed: busy ? null : onGuest,
          child: const Text('游客体验'),
        );
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: SizedBox(
              width: width,
              child: EntryGlassPanel(
                key: ValueKey(
                  restore == null
                      ? 'desktop-welcome-first'
                      : 'desktop-welcome-returning',
                ),
                padding: EdgeInsets.all(wide ? 30 : 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (restore != null) ...[
                      brand,
                      const SizedBox(height: 18),
                      const Divider(height: 1),
                      const SizedBox(height: 20),
                    ],
                    if (wide)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: restore == null
                                  ? Center(child: brand)
                                  : _account(
                                      context,
                                      restore,
                                      inline: width >= 840,
                                    ),
                            ),
                            const VerticalDivider(width: 48),
                            Expanded(child: platforms),
                          ],
                        ),
                      )
                    else ...[
                      if (restore == null)
                        brand
                      else
                        _account(context, restore, inline: false),
                      const SizedBox(height: 20),
                      platforms,
                    ],
                    const SizedBox(height: 22),
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    if (wide)
                      Row(
                        children: [
                          Expanded(child: consent),
                          const SizedBox(width: 12),
                          footer,
                        ],
                      )
                    else ...[
                      consent,
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: footer,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _brandHeader(BuildContext context) => Row(
    children: [
      const EntryGlassMark(key: ValueKey('welcome-glass-mark'), size: 46),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          'Mesting Music',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
    ],
  );

  Widget _account(
    BuildContext context,
    LastLoginInfo account, {
    required bool inline,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    // The outer panel already knows its width. Keep this subtree compatible
    // with the intrinsic measurement that sizes the desktop column divider.
    final identity = Row(
      children: [
        PlatformAvatar(
          key: ValueKey(
            'welcome-avatar-${account.platform.name}-${account.ownerId}',
          ),
          url: account.avatarUrl,
          size: 46,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                account.nickname.isEmpty
                    ? account.platform.label
                    : account.nickname,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (account.nickname.isNotEmpty) Text(account.platform.label),
            ],
          ),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 14,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ?lastMenu,
        FilledButton(
          onPressed: busy ? null : onRestore,
          style: FilledButton.styleFrom(
            minimumSize: const Size(120, accountActionHeight),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
            backgroundColor: dark
                ? const Color(0xff3c4b63)
                : const Color(0xffc9d5e7),
            disabledBackgroundColor: restoring
                ? dark
                      ? const Color(0xff3c4b63)
                      : const Color(0xffc9d5e7)
                : null,
            foregroundColor: colors.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Visibility(
                visible: !restoring,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: const Text(
                  '继续登录',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (restoring)
                Positioned.fill(
                  child: Center(
                    child: MusicActivityIndicator.windows(
                      key: const ValueKey('welcome-restoring-last-login'),
                      label: '正在继续登录',
                      color: colors.onSurface,
                      radius: 9,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('上次登录账号', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        if (inline) const Spacer(),
        Container(
          key: const ValueKey('welcome-last-login'),
          constraints: const BoxConstraints(minHeight: 108),
          decoration: BoxDecoration(
            color: dark ? const Color(0x302b405f) : const Color(0x66eef4ff),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: dark ? const Color(0xff485b73) : const Color(0xffbfcee3),
            ),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: inline ? 20 : 14,
            vertical: 14,
          ),
          child: inline
              ? Row(
                  children: [
                    Expanded(child: identity),
                    const SizedBox(width: 6),
                    actions,
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [identity, const SizedBox(height: 8), actions],
                ),
        ),
        if (inline) const Spacer(),
      ],
    );
  }

  Widget _platformChoices(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Text('选择平台', style: Theme.of(context).textTheme.titleLarge),
      for (final platform in MusicPlatform.values)
        EntryChoiceTile(
          key: ValueKey('welcome-${platform.name}-login'),
          title: '${platform.label}登录',
          leading: DesktopEntryPlatformMark(platform),
          onTap: busy ? null : () => onPlatform(platform),
        ),
    ],
  );
}
