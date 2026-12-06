import '../../../shared/widgets/beta_popup_menu_button.dart';
import '../../music_platform/presentation/platform_app_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_entry_transition_cache.dart';
import '../../legal/presentation/disclaimer_dialog.dart';
import '../../legal/presentation/legal_documents_page.dart';
import '../../legal/domain/legal_documents.dart';
import '../../music_platform/presentation/platform_login_options_page.dart';
import '../../music_platform/data/last_platform_login.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';
import '../beta_account_choice.dart';
import '../beta_entry_flow.dart';
import 'entry_glass.dart';
import 'beta_consent_row.dart';
import 'desktop_welcome_view.dart';

/// Every entry/form uses a painted page with reversible spatial movement.
Route<T> betaEntryRoute<T>(Widget page) => betaContentRoute<T>(page);

/// Login surfaces paint behind the caption buttons and inset their own controls.
Route<T> betaLoginRoute<T>(Widget page) =>
    betaContentRoute<T>(page, desktopFullBleed: true);

class BetaWelcomePage extends ConsumerStatefulWidget {
  const BetaWelcomePage({this.onExperience, super.key});
  final VoidCallback? onExperience;
  @override
  ConsumerState<BetaWelcomePage> createState() => _BetaWelcomePageState();
}

class _BetaWelcomePageState extends ConsumerState<BetaWelcomePage> {
  late bool _accepted = hasAcceptedLegalDocuments(
    ref.read(sharedPreferencesProvider),
  );
  bool _opening = false;
  bool _restoringLastLogin = false;
  Future<bool> _consent() async {
    if (!_accepted) {
      showMusicNotice(
        context,
        icon: Icons.info_outline,
        title: '请先阅读并同意协议与隐私政策',
        message: '',
      );
      return false;
    }
    await saveLegalDocumentConsent(ref.read(sharedPreferencesProvider));
    return mounted;
  }

  Future<void> _platform(MusicPlatform platform) async {
    // Acquire before consent persistence, not after its asynchronous write.
    if (_opening) return;
    setState(() => _opening = true);
    try {
      if (!await _consent() || !mounted) return;
      await _openPlatform(platform);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openPlatform(MusicPlatform platform) async {
    final result = await Navigator.of(
      context,
    ).push<bool>(betaLoginRoute(PlatformLoginOptionsPage(platform: platform)));
    if (mounted && result == true) widget.onExperience?.call();
  }

  Future<void> _lastLogin(LastLoginInfo login, {bool forget = false}) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _restoringLastLogin = _accepted && !forget;
    });
    try {
      final account = ref.read(platformAccountProvider.notifier);
      if (forget) {
        await account.forgetLastLogin(login.ownerId);
        return;
      }
      if (!await _consent() || !mounted) return;
      final result = await account.restoreLastLogin(
        login.ownerId,
        isCurrent: () => mounted,
      );
      if (!mounted) return;
      setState(() => _restoringLastLogin = false);
      switch (result) {
        case LastLoginRestore.restored:
          widget.onExperience?.call();
        case LastLoginRestore.expired:
          _lastLoginNotice('上次登录已失效，请重新登录');
          await _openPlatform(login.platform);
        case LastLoginRestore.unavailable:
          _lastLoginNotice('上次登录已变化，请重新选择');
      }
    } on Object {
      if (mounted) {
        _lastLoginNotice(forget ? '忘记账号未完成，请重试' : '暂时无法恢复登录，请重试或使用普通登录');
      }
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _restoringLastLogin = false;
        });
      }
    }
  }

  void _lastLoginNotice(String title) => showMusicNotice(
    context,
    icon: Icons.info_outline,
    title: title,
    message: '',
  );

  Future<void> _guest() async {
    await ref
        .read(betaAccountChoiceProvider.notifier)
        .select(BetaAccountChoice.guest);
    await ref.read(betaEntryFlowProvider.notifier).finish();
    if (mounted) widget.onExperience?.call();
  }

  void _legal(LegalDocumentType type) => Navigator.of(
    context,
  ).push(betaEntryRoute(Scaffold(body: LegalDocumentPage(documentType: type))));

  @override
  Widget build(BuildContext context) => BetaEntryTransitionCache(
    cacheIncoming: false,
    child: Scaffold(
      key: const ValueKey('beta10-welcome-page'),
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: EntryGlassBackdrop(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              if (isWindowsDesktop) {
                final last = ref.watch(lastPlatformLoginProvider).asData?.value;
                return DesktopWelcomeView(
                  last: last,
                  lastMenu: last == null ? null : _lastLoginMenu(last),
                  busy: _opening,
                  restoring: _restoringLastLogin,
                  onPlatform: _platform,
                  onRestore: last == null ? null : () => _lastLogin(last),
                  onGuest: _guest,
                  consent: _consentRow(desktop: true),
                );
              }
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (bounds.maxHeight - 36).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: EntryGlassMark(
                                  key: const ValueKey('welcome-glass-mark'),
                                  size: (bounds.maxHeight * .38).clamp(
                                    142,
                                    292,
                                  ),
                                  animate: true,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Mesting Music',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 30),
                            child: _loginPanel(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );

  Widget _consentRow({bool desktop = false}) => BetaConsentRow(
    desktop: desktop,
    accepted: _accepted,
    linkColor: Theme.of(context).colorScheme.primary,
    onChanged: (value) => setState(() => _accepted = value),
    onAgreement: () => _legal(LegalDocumentType.userAgreement),
    onPrivacy: () => _legal(LegalDocumentType.privacyPolicy),
  );

  Widget _lastLoginMenu(LastLoginInfo last) {
    const tooltip = '上次登录账号选项';
    void forget(bool _) => _lastLogin(last, forget: true);
    List<PopupMenuEntry<bool>> choices(BuildContext _) => const [
      PopupMenuItem(
        key: ValueKey('welcome-forget-last-login'),
        value: true,
        child: Text('忘记此账号'),
      ),
    ];
    if (isWindowsDesktop) {
      return _opening
          ? const SizedBox.square(
              dimension: DesktopWelcomeView.accountActionHeight,
            )
          : BetaPopupMenuButton<bool>(
              key: const ValueKey('welcome-last-login-menu'),
              tooltip: tooltip,
              profileMotion: true,
              desktopMenuWidth: 152,
              desktopOutlinedTriggerSize:
                  DesktopWelcomeView.accountActionHeight,
              itemBuilder: choices,
              onSelected: forget,
            );
    }
    return PopupMenuButton<bool>(
      key: const ValueKey('welcome-last-login-menu'),
      icon: const Icon(Icons.more_horiz_rounded),
      tooltip: tooltip,
      enabled: !_opening,
      onSelected: forget,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      itemBuilder: choices,
    );
  }

  Widget _loginPanel() {
    final last = ref.watch(lastPlatformLoginProvider).asData?.value;
    Widget login(MusicPlatform platform, String label) => BetaGlassButton(
      key: ValueKey('welcome-${platform.name}-login'),
      brandColor: platformBrandColor(platform),
      horizontalPadding: 10,
      interactionEnabled: !_opening,
      onPressed: () => _platform(platform),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlatformAppIcon(platform, size: 20, glyphOnly: true),
          const SizedBox(width: 8),
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ],
      ),
    );
    final netease = login(MusicPlatform.netease, '网易云登录');
    final qishui = login(MusicPlatform.qishui, '汽水登录');
    return EntryGlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // A large text setting can reflow the pair without reducing type.
          final minPair = MediaQuery.textScalerOf(context).scale(15) * 11 + 106;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (last != null) ...[
                EntryChoiceTile(
                  key: const ValueKey('welcome-last-login'),
                  title: '上次登录账号',
                  subtitle: last.nickname.isEmpty
                      ? last.platform.label
                      : '${last.platform.label} · ${last.nickname}',
                  leading: PlatformAppIcon(last.platform),
                  highlight: true,
                  onTap: _opening ? null : () => _lastLogin(last),
                  // Keep the menu in the card, with its own hit target.
                  trailing: _lastLoginMenu(last),
                ),
                const SizedBox(height: 10),
              ],
              login(MusicPlatform.kugou, '酷狗登录'),
              const SizedBox(height: 10),
              if (constraints.maxWidth >= minPair)
                Row(
                  children: [
                    Expanded(child: netease),
                    const SizedBox(width: 10),
                    Expanded(child: qishui),
                  ],
                )
              else ...[
                netease,
                const SizedBox(height: 9),
                qishui,
              ],
              const SizedBox(height: 9),
              BetaGlassButton(
                interactionEnabled: !_opening,
                onPressed: _guest,
                child: const Text('游客体验'),
              ),
              const SizedBox(height: 11),
              _consentRow(),
            ],
          );
        },
      ),
    );
  }
}
