import '../../../shared/widgets/apple_settings.dart';
import '../../themes/theme_pack/theme_pack.dart';
import '../../themes/theme_pack/bikini_heading.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import '../../themes/profile_effect_style.dart';
import '../../profile/presentation/vip_profile_effects.dart';
import '../membership_badge_provider.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import 'netease_personal_statistics.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../domain/platform_session.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../auth/presentation/beta_account_card.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../settings/presentation/settings_page.dart';
import '../../themes/beta_appearance.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../platform_profile_provider.dart';
import '../netease/netease_membership_page.dart';
import '../netease/netease_profile_status.dart';
import '../netease/full/netease_full_page.dart';
import 'personal_library_sections.dart';
import 'platform_account_page.dart';
import 'platform_avatar.dart';
import 'platform_design.dart';
import 'platform_library_page.dart';
import 'platform_login_options_page.dart';
import 'kugou_accounts_page.dart';
import 'netease_accounts_page.dart';
import 'kugou_listening_profile_pages.dart';
import 'kugou_official_page.dart';
import 'kugou_social_pages.dart';
import 'kugou_standard_authorization_page.dart';
import 'platform_profile_edit_page.dart';
import 'unified_reward_page.dart';
import '../../themes/music_typography.dart';

/// Personal library composition is independent of the account card used by
/// Settings. Only real library/profile data is shown; reference statistics are
/// never copied from the supplied screenshot.
class BetaPersonalProfile extends ConsumerStatefulWidget {
  const BetaPersonalProfile({this.openSettings = false, super.key});

  final bool openSettings;

  @override
  ConsumerState<BetaPersonalProfile> createState() =>
      BetaPersonalProfileState();
}

class BetaPersonalProfileState extends ConsumerState<BetaPersonalProfile> {
  final _accountAnchor = GlobalKey(debugLabel: 'personal-account-menu-anchor');
  final _settingsHeading = GlobalKey(debugLabel: 'personal-settings-heading');
  bool _menuOpen = false;
  final _vipAvatarKey = VipEffectAnchorHandle();

  @override
  void initState() {
    super.initState();
    if (widget.openSettings) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSettings(animate: false);
      });
    }
  }

  Future<void> _showSettings({bool animate = true}) async {
    final target = _settingsHeading.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(
      target,
      duration: !animate || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 290),
      curve: Curves.easeOutCubic,
    );
  }

  void _open(Widget page) =>
      Navigator.of(context).push(betaContentRoute<void>(page));
  Future<void> _sign() async => _open(const UnifiedRewardPage());

  /// Shared by the real button and the fixed interaction diagnostic. Never
  /// enqueue duplicate popovers when two taps arrive before the barrier paints.
  Future<void> openAccountMenu({
    ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
  }) async {
    if (_menuOpen) return;
    final box = _accountAnchor.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    _menuOpen = true;
    final account = ref.read(platformAccountProvider).value;
    try {
      // Reuse Qishui's anchored glass route and reversible liquid motion. The
      // existing diagnostic still leases the exact route through this callback.
      final action = await showBetaGlassPopover<String>(
        context: context,
        anchor: anchor,
        requestFocus:
            FocusManager.instance.highlightMode ==
            FocusHighlightMode.traditional,
        dismissImmediatelyOnSelection: (_) => true,
        onRouteCreated: onRouteCreated,
        builder: (sheet) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in [
                if (account != null)
                  ('edit', '编辑个人资料', CupertinoIcons.person_crop_circle),
                ('switch', '切换音乐平台', CupertinoIcons.arrow_2_circlepath),
                // Android already shows these groups below the profile.
                if (kIsWeb || defaultTargetPlatform != TargetPlatform.android)
                  ('settings', '设置', CupertinoIcons.gear_alt),
                if (account?.platform == MusicPlatform.kugou)
                  ('kugouAccounts', '切换酷狗账号', CupertinoIcons.person_2),
                if (account?.platform == MusicPlatform.netease)
                  ('neteaseAccounts', '切换网易云账号', CupertinoIcons.person_2),
                if (ref.read(platformAccountProvider).value?.platform ==
                    MusicPlatform.kugou)
                  (
                    'authorizeKugou',
                    '验证酷狗官方功能',
                    CupertinoIcons.checkmark_shield,
                  ),
                if (account?.platform == MusicPlatform.qishui)
                  (
                    'account',
                    '管理当前账号',
                    CupertinoIcons.person_crop_circle_badge_checkmark,
                  ),
                if (ref.read(platformAccountProvider).value != null)
                  ('createPlaylist', '新建歌单', CupertinoIcons.plus_circle),
              ])
                ListTile(
                  leading: Icon(entry.$3),
                  title: Text(entry.$2),
                  onTap: () => Navigator.pop(sheet, entry.$1),
                ),
            ],
          ),
        ),
      );
      if (!mounted) return;
      if (action == 'settings') {
        await context.push<void>('/music/settings');
        return;
      }
      if (action == 'edit') _open(const PlatformProfileEditPage());
      if (action == 'switch') {
        await openMusicPlatformSwitch(context);
        return;
      }
      if (action == 'kugouAccounts') {
        await showDialog<void>(
          context: context,
          builder: (_) => const KugouAccountsPage(inDialog: true),
        );
      }
      if (action == 'neteaseAccounts' && mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => const NeteaseAccountsPage(),
        );
      }
      if (action == 'authorizeKugou') {
        final session = ref.read(platformAccountProvider).value;
        if (session?.platform == MusicPlatform.kugou && mounted) {
          await openKugouStandardAuthorization(context, session!);
        }
      }
      if (action == 'account') {
        final session = ref.read(platformAccountProvider).value;
        if (session != null) {
          _open(PlatformAccountPage(platform: session.platform));
        }
      }
      if (action == 'createPlaylist') {
        final account = ref.read(platformAccountProvider).value;
        if (account != null && mounted) {
          await createPlatformPlaylist(context, ref);
        }
      }
    } finally {
      _menuOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only identity changes rebuild the page structure. Profile metadata,
    // favorites, counts and playlists subscribe inside their own sections.
    final session = ref.watch(platformAccountProvider).value;
    final netease = ref.watch(usesNeteaseProvider);
    final embeddedSettings = ref.watch(embeddedPersonalSettingsProvider);
    final themed = BikiniHeading.enabled(context);
    final heading = _PersonalHeading(
      accountAnchor: _accountAnchor,
      onAccount: openAccountMenu,
      netease: netease,
    );
    final useProfilePalette =
        embeddedSettings &&
        Theme.of(context).brightness == Brightness.light &&
        !hasBikiniTheme(context);
    final profile = PlatformStyle(
      // Keep the scroll/sliver tree stable when membership facts arrive.
      child: Consumer(
        builder: (context, ref, child) => VipProfileEffects(
          enabled:
              session != null &&
              (ref.watch(membershipPresentationTierProvider) != null ||
                  ref.watch(profileEffectProvider) !=
                      ProfileEffectStyle.petals),
          avatarKey: _vipAvatarKey,
          child: child!,
        ),
        child: CustomScrollView(
          key: PageStorageKey(
            'personal-profile:${session?.ownerId ?? 'guest'}',
          ),
          slivers: [
            _ProfilePart(
              key: const ValueKey('profile-heading-sliver'),
              child: themed
                  ? BikiniHeading(scene: BikiniScene.profile, child: heading)
                  : Padding(
                      padding: EdgeInsets.only(
                        top: MediaQuery.paddingOf(context).top + 14,
                      ),
                      child: heading,
                    ),
            ),
            _ProfilePart(
              key: const ValueKey('profile-identity-sliver'),
              child: session == null
                  ? const Padding(
                      padding: EdgeInsets.all(22),
                      child: BetaAccountCard(),
                    )
                  : _PersonalIdentity(session, avatarKey: _vipAvatarKey),
            ),
            _ProfilePart(
              key: const ValueKey('profile-quick-sliver'),
              child:
                  session != null &&
                      (session.platform == MusicPlatform.kugou ||
                          session.platform == MusicPlatform.netease)
                  ? _SignedInProfileCards(session: session, onSign: _sign)
                  : _PersonalQuickActions(
                      signedIn: session != null,
                      netease: netease,
                      signing: false,
                      onSign: _sign,
                    ),
            ),
            if (!netease && session?.platform != MusicPlatform.kugou) ...[
              const _ProfilePart(child: _PersonalMusicHeading()),
              const _ProfilePart(child: PersonalLikedPlaylist()),
              const PersonalPlaylistGroups(),
            ],
            if (netease)
              const _ProfilePart(child: NeteaseFullNavigation(tab: '我的')),
            // The fixed heading is a scroll target even before the lazy
            // settings groups mount. Qishui uses its own profile root.
            if (embeddedSettings) ...[
              _ProfilePart(
                child: Padding(
                  key: _settingsHeading,
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 12),
                  child: Text(
                    '设置',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              const SettingsSectionsSliver(embedded: true, bottom: 20),
            ],
            SliverToBoxAdapter(
              child: SizedBox(
                height: BetaContentInsets.musicBottomOf(
                  context,
                  editorialBottomClearance,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (!useProfilePalette) return profile;
    final theme = Theme.of(context);
    return ColoredBox(
      color: Colors.white,
      child: Theme(
        data: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            surface: Colors.white,
            surfaceContainerLow: AppleSettingsScope.lightProfileCard,
          ),
        ),
        child: profile,
      ),
    );
  }
}

/// A separate sliver is important here: a single large Column keeps all six
/// glass layers in its paint traversal while any part of the header is visible.
/// The viewport can omit a fully offscreen part, without disposing its state or
/// replacing its live material with a screenshot. Text/image repaints stay local.
class _ProfilePart extends StatelessWidget {
  const _ProfilePart({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      SliverToBoxAdapter(child: RepaintBoundary(child: child));
}

class _PersonalHeading extends StatelessWidget {
  const _PersonalHeading({
    required this.onAccount,
    required this.accountAnchor,
    required this.netease,
  });
  final VoidCallback onAccount;
  final GlobalKey accountAnchor;
  final bool netease;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 8, 18, 12),
    child: GlassBackdropGroup(
      // Sharing is opt-in and conservative: scales, shadows or read margins
      // that overlap return to independent passes, including during a press.
      requireDisjointBounds: true,
      child: Row(
        children: [
          Text(
            '我的',
            style: TextStyle(
              fontSize: MusicTypography.largeTitleSize,
              fontWeight: MusicTypography.titleWeight,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          BetaGlassButton(
            key: accountAnchor,
            label: '账号选项',
            width: 48,
            height: 48,
            themeSurface: true,
            onPressed: onAccount,
            child: Icon(
              CupertinoIcons.ellipsis,
              color: netease && !hasBikiniTheme(context)
                  ? BetaAppearance.neteaseMenuDots
                  : null,
            ),
          ),
        ],
      ),
    ),
  );
}

class _PersonalIdentity extends ConsumerWidget {
  const _PersonalIdentity(this.session, {required this.avatarKey});
  final VipEffectAnchorHandle avatarKey;
  final PlatformSession session;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(platformProfileProvider).value;
    final membership = ref.watch(membershipPresentationTierProvider);
    final themed = BikiniHeading.enabled(context);
    final nickname = Text(
      profile?.nickname ?? session.nickname,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: themed ? 22 : MusicTypography.titleSize,
        fontWeight: MusicTypography.titleWeight,
      ),
    );
    final avatar = GestureDetector(
      onTap: () => Navigator.of(
        context,
      ).push(betaContentRoute<void>(const PlatformProfileEditPage())),
      child: Semantics(
        button: true,
        label: '编辑个人资料',
        child: VipEffectAnchor(
          handle: avatarKey,
          child: PlatformAvatar(
            personal: true,
            url: ref.watch(platformAccountAvatarProvider(session.ownerId)),
            size: themed ? 72 : 104,
          ),
        ),
      ),
    );
    final name = Wrap(
      alignment: themed ? WrapAlignment.start : WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        if (membership != null) VipGoldText(child: nickname) else nickname,
        const NeteaseLocalSvipBadge(inline: true),
      ],
    );
    final description = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: themed
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        name,
        if (profile?.signature?.isNotEmpty == true)
          Padding(
            padding: EdgeInsets.only(
              top: 8,
              left: themed ? 0 : 10,
              right: themed ? 0 : 10,
            ),
            child: Text(
              profile!.signature!,
              textAlign: themed ? TextAlign.start : TextAlign.center,
              maxLines: themed ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: themed ? const TextStyle(fontSize: 13) : null,
            ),
          ),
      ],
    );

    return Column(
      children: [
        if (session.platform == MusicPlatform.netease)
          Padding(
            // The avatar's frame and effects extend outside its image bounds.
            padding: EdgeInsets.fromLTRB(18, themed ? 12 : 0, 18, 16),
            child: NeteaseOwnStatusChip(
              key: ObjectKey(session),
              account: session,
            ),
          ),
        if (themed)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
            child: Row(
              children: [
                avatar,
                const SizedBox(width: 16),
                Expanded(child: description),
              ],
            ),
          )
        else ...[
          avatar,
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: description,
          ),
          const SizedBox(height: 18),
        ],
      ],
    );
  }
}

/// Keep the profile header and settings slivers separate from these controls.
class _SignedInProfileCards extends ConsumerWidget {
  const _SignedInProfileCards({required this.session, required this.onSign});

  final PlatformSession session;
  final VoidCallback onSign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final netease = session.platform == MusicPlatform.netease;
    Color? utilityInk(BetaFeatureTone tone) =>
        netease ? BetaAppearance.feature(context, tone) : null;
    Widget card(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow.withValues(alpha: .42),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .34)),
        borderRadius: BorderRadius.circular(19),
      ),
      child: child,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          card(
            Column(
              children: [
                if (netease)
                  NeteasePersonalStatistics(session: session, grouped: true)
                else
                  KugouPersonalStatistics(
                    session: session,
                    grouped: true,
                    onOpenOfficial: (uri) =>
                        openKugouOfficialPage(context, ref, session, uri),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                  child: Column(
                    spacing: 8,
                    children: [
                      Row(
                        spacing: 8,
                        children: [
                          _ProfileCardQuickLink(
                            title: '最近',
                            icon: CupertinoIcons.clock,
                            ink: utilityInk(BetaFeatureTone.insights),
                            onPressed: () =>
                                context.push('/music/library?view=recent'),
                          ),
                          _ProfileCardQuickLink(
                            title: '已下载',
                            icon: CupertinoIcons.arrow_down_circle,
                            ink: utilityInk(BetaFeatureTone.downloads),
                            onPressed: () => openAudioDownloads(
                              context,
                              downloadedOnly: true,
                            ),
                          ),
                        ],
                      ),
                      if (netease)
                        Row(
                          spacing: 8,
                          children: [
                            _ProfileCardQuickLink(
                              title: '签到',
                              icon: CupertinoIcons.calendar_badge_plus,
                              onPressed: onSign,
                            ),
                            _ProfileCardQuickLink(
                              title: '会员',
                              icon: CupertinoIcons.star_circle,
                              onPressed: () => Navigator.of(context).push(
                                betaContentRoute<void>(
                                  const NeteaseMembershipPage(),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!netease) card(KugouSocialShortcuts(session, onSign: onSign)),
        ],
      ),
    );
  }
}

class _ProfileCardQuickLink extends StatelessWidget {
  const _ProfileCardQuickLink({
    required this.title,
    required this.icon,
    required this.onPressed,
    this.ink,
  });

  final String title;
  final IconData icon;
  final VoidCallback onPressed;
  final Color? ink;

  @override
  Widget build(BuildContext context) => Expanded(
    child: BetaGlassButton(
      onPressed: onPressed,
      height: 46,
      horizontalPadding: 8,
      child: Row(
        children: [
          Icon(
            icon,
            size: 19,
            color:
                ink ??
                (hasBikiniTheme(context)
                    ? Theme.of(context).colorScheme.primary
                    : BetaAppearance.accent(Theme.of(context).brightness)),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(CupertinoIcons.chevron_right, size: 12),
        ],
      ),
    ),
  );
}

class _PersonalQuickActions extends StatelessWidget {
  const _PersonalQuickActions({
    required this.signedIn,
    required this.netease,
    required this.signing,
    required this.onSign,
  });
  final bool signedIn, netease, signing;
  final VoidCallback onSign;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 24, 18, 16),
    child: GlassBackdropGroup(
      requireDisjointBounds: true,
      child: Row(
        children: [
          _PersonalQuickLink(
            '最近',
            CupertinoIcons.clock,
            () => context.push('/music/library?view=recent'),
            tone: BetaFeatureTone.insights,
          ),
          _PersonalQuickLink(
            '已下载',
            CupertinoIcons.arrow_down_circle,
            () => openAudioDownloads(context, downloadedOnly: true),
            tone: BetaFeatureTone.downloads,
          ),
          _PersonalQuickLink(
            netease ? '签到' : '签到与会员',
            CupertinoIcons.calendar,
            signedIn && !signing ? onSign : null,
            loading: signing,
          ),
          if (netease)
            _PersonalQuickLink(
              '会员',
              CupertinoIcons.star_circle,
              signedIn
                  ? () => Navigator.of(context).push(
                      betaContentRoute<void>(const NeteaseMembershipPage()),
                    )
                  : null,
            ),
        ],
      ),
    ),
  );
}

class _PersonalQuickLink extends StatelessWidget {
  const _PersonalQuickLink(
    this.title,
    this.icon,
    this.action, {
    this.loading = false,
    this.tone = BetaFeatureTone.action,
  });
  final String title;
  final IconData icon;
  final VoidCallback? action;
  final bool loading;
  final BetaFeatureTone tone;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: BetaGlassButton(
        onPressed: action,
        loading: loading,
        height: 62,
        horizontalPadding: 5,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: action == null
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : BetaAppearance.feature(context, tone),
            ),
            const SizedBox(height: 5),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: MusicTypography.captionSize,
                fontWeight: MusicTypography.bodyWeight,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PersonalMusicHeading extends StatelessWidget {
  const _PersonalMusicHeading();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 10),
      EditorialSection('我的音乐', fontWeight: MusicTypography.titleWeight),
    ],
  );
}
