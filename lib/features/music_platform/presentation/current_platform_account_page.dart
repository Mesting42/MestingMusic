import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/beta_page_motion.dart';
import '../../auth/presentation/entry_glass.dart';
import '../../settings/presentation/music_network_diagnostics_page.dart';
import '../domain/platform_session.dart';
import 'platform_avatar.dart';

/// Presentation only. Account owners retain their existing refresh, logout
/// and platform-specific profile providers.
class CurrentPlatformAccountSurface extends StatelessWidget {
  const CurrentPlatformAccountSurface({
    required this.owner,
    required this.name,
    required this.avatarUrl,
    required this.onLogout,
    this.working = false,
    this.loggingOut = false,
    this.onRefresh,
    this.refreshLabel,
    this.status,
    this.hasError = false,
    this.errorTitle = '退出未完成',
    super.key,
  });

  final PlatformSession owner;
  final String name, avatarUrl;
  final VoidCallback onLogout;
  final VoidCallback? onRefresh;
  final String? refreshLabel, status;
  final String errorTitle;
  final bool working, loggingOut, hasError;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return EntryChoiceFrame(
      routeKey: const ValueKey('platform-account-opaque-page'),
      children: [
        const EntryBrandHeading(title: '当前账号'),
        const SizedBox(height: 24),
        EntryGlassPanel(
          child: EntryChoiceTile(
            title: name.isEmpty ? '${owner.platformLabel}账号' : name,
            subtitle: '${owner.platformLabel}账号',
            leading: PlatformAvatar(url: avatarUrl, size: 48),
            trailing: const EntryCurrentStatus('已登录'),
          ),
        ),
        const SizedBox(height: 18),
        EntryGlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (onRefresh != null && refreshLabel != null)
                EntryChoiceTile(
                  title: refreshLabel!,
                  leading: const Icon(CupertinoIcons.arrow_clockwise),
                  onTap: working ? null : onRefresh,
                ),
              EntryChoiceTile(
                key: const ValueKey('platform-current-sign-out'),
                title: '退出登录',
                leading: Icon(Icons.logout_rounded, color: colors.error),
                busy: loggingOut,
                onTap: working ? null : onLogout,
              ),
              if (status case final feedback?)
                Semantics(
                  liveRegion: true,
                  child: hasError
                      ? EntryChoiceTile(
                          title: errorTitle,
                          subtitle: feedback,
                          leading: Icon(
                            Icons.warning_amber_rounded,
                            color: colors.error,
                          ),
                          trailing: Text(
                            '查看连接诊断',
                            style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onTap: () => Navigator.of(context).push(
                            betaContentRoute<void>(
                              const MusicNetworkDiagnosticsPage(),
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(feedback),
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
