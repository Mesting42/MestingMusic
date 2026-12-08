import '../guest_platform.dart';
import '../../../app/windows/desktop_glass.dart';
import '../../../app/windows/desktop_profile_layout.dart';
import '../../../core/platform/windows_desktop.dart';
import 'desktop_profile_library.dart';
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
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../../shared/widgets/beta_popover_anchor.dart';
import '../../auth/presentation/beta_account_card.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../experience/presentation/player_output_dialog.dart';
import 'music_effects_page.dart';
import '../../settings/presentation/settings_page.dart';
import '../../themes/beta_appearance.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../platform_profile_provider.dart';
import '../netease/netease_membership_page.dart';
import '../netease/netease_profile_status.dart';
import '../netease/netease_features_page.dart';
import '../netease/netease_features_repository.dart';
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
    if (isWindowsDesktop) {
      await context.push('/music/settings');
      return;
    }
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
      final action = await showBetaProfileMenu<String>(
        context: context,
        anchor: anchor,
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
                if (isWindowsDesktop)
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
      if (mounted && action == 'settings') {
        await _showSettings();
        return;
      }
      if (!mounted) return;
      if (action == 'edit') openPlatformProfileEditor(context);
      if (action == 'switch') {
        await openMusicPlatformSwitch(context);
        return;
      }
      if (action == 'kugouAccounts') {
        await showDialog<void>(
          context: context,
          builder: (_) => const KugouAccountsPage(inDialog: true),
        );
        return;
      }
      if (action == 'neteaseAccounts') {
        await showDialog<void>(
          context: context,
          builder: (_) => const NeteaseAccountsPage(),
        );
        return;
      }
      if (action == 'authorizeKugou') {
        final session = ref.read(platformAccountProvider).value;
        if (session?.platform == MusicPlatform.kugou) {
          await openKugouStandardAuthorization(context, session!);
        }
        return;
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
    );
    if (isWindowsDesktop) {
      final onAvatar = session == null
          ? const BetaAccountCard()
          : _PersonalIdentity(session, avatarKey: _vipAvatarKey);
      return PlatformStyle(
        child: CustomScrollView(
          key: PageStorageKey(
            'personal-profile:${session?.ownerId ?? 'guest'}',
          ),
          slivers: [
            _ProfilePart(
              child: DesktopProfileHeading(
                status: session?.platform == MusicPlatform.netease
                    ? NeteaseOwnStatusChip(
                        key: ObjectKey(session),
                        account: session!,
                      )
                    : null,
                actions: [
                  DesktopProfileAction(
                    icon: CupertinoIcons.arrow_left_right,
                    label:
                        session?.platformLabel ??
                        ref.watch(activeGuestPlatformProvider)?.label ??
                        '切换平台',
                    onPressed: () => openMusicPlatformSwitch(context),
                  ),
                  const SizedBox(width: 9),
                  BetaPopoverAnchor(
                    key: _accountAnchor,
                    radius: 20,
                    foreground: Center(
                      child: Icon(
                        CupertinoIcons.ellipsis,
                        color: BetaAppearance.neteaseMenuDots,
                      ),
                    ),
                    child: DesktopGlass(
                      radius: 20,
                      child: IconButton(
                        tooltip: '账号选项',
                        onPressed: openAccountMenu,
                        icon: Icon(
                          CupertinoIcons.ellipsis,
                          color: BetaAppearance.neteaseMenuDots,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _ProfilePart(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 0, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    onAvatar,
                    if (session?.platform == MusicPlatform.kugou) ...[
                      const SizedBox(height: 16),
                      _DesktopProfileServices(
                        signedIn: true,
                        netease: false,
                        kugou: session,
                        onSign: _sign,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            _ProfilePart(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 0, 24, 0),
                child: DesktopProfileLibrary(
                  signedIn: session != null,
                  services: session?.platform == MusicPlatform.kugou
                      ? null
                      : _DesktopProfileServices(
                          signedIn: session != null,
                          netease: netease,
                          onSign: _sign,
                        ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: BetaContentInsets.musicBottomOf(context, 18),
              ),
            ),
          ],
        ),
      );
    }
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
              child: _PersonalQuickActions(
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
  Widget build(BuildContext context) {
    final body = SliverToBoxAdapter(child: RepaintBoundary(child: child));
    if (!isWindowsDesktop) return body;
    return SliverLayoutBuilder(
      builder: (context, constraints) => SliverPadding(
        padding: EdgeInsets.symmetric(
          horizontal: ((constraints.crossAxisExtent - 1592) / 2).clamp(
            0.0,
            double.infinity,
          ),
        ),
        sliver: body,
      ),
    );
  }
}

class _PersonalHeading extends StatelessWidget {
  const _PersonalHeading({
    required this.onAccount,
    required this.accountAnchor,
  });
  final VoidCallback onAccount;
  final GlobalKey accountAnchor;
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
            onPressed: onAccount,
            child: const Icon(CupertinoIcons.ellipsis),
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
      textAlign: isWindowsDesktop ? TextAlign.start : TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: isWindowsDesktop
            ? 25
            : (themed ? 22 : MusicTypography.titleSize),
        fontWeight: MusicTypography.titleWeight,
      ),
    );
    final avatar = GestureDetector(
      onTap: () => openPlatformProfileEditor(context),
      child: Semantics(
        button: true,
        label: '编辑个人资料',
        child: VipEffectAnchor(
          handle: avatarKey,
          child: PlatformAvatar(
            personal: true,
            url: ref.watch(platformAccountAvatarProvider(session.ownerId)),
            fallbackUrl: session.avatarUrl,
            owner: isWindowsDesktop ? session.ownerId : null,
            size: isWindowsDesktop ? 80 : (themed ? 72 : 104),
          ),
        ),
      ),
    );
    final name = Wrap(
      alignment: themed || isWindowsDesktop
          ? WrapAlignment.start
          : WrapAlignment.center,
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
    final statistics = session.platform == MusicPlatform.netease
        ? NeteasePersonalStatistics(session: session, desktop: isWindowsDesktop)
        : KugouPersonalStatistics(
            session: session,
            onOpenOfficial: (uri) =>
                openKugouOfficialPage(context, ref, session, uri),
          );
    if (isWindowsDesktop) {
      final edit = DesktopProfileAction(
        icon: CupertinoIcons.person,
        label: '编辑资料',
        onPressed: () => openPlatformProfileEditor(context),
      );
      return VipProfileEffects(
        desktopHeader: true,
        enabled:
            membership != null ||
            ref.watch(profileEffectProvider) != ProfileEffectStyle.petals,
        avatarKey: avatarKey,
        child: DesktopProfileIdentity.spotlight(
          child: _DesktopPersonalIdentity(
            avatar: avatar,
            name: name,
            statistics: statistics,
            edit: edit,
          ),
        ),
      );
    }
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
        if (session.platform == MusicPlatform.kugou)
          KugouSocialShortcuts(session),
        statistics,
      ],
    );
  }
}

/// Keep the four metrics centered in their own column. In snapped windows the
/// metrics reflow below the portrait and the edit action stays reachable.
class _DesktopPersonalIdentity extends StatelessWidget {
  const _DesktopPersonalIdentity({
    required this.avatar,
    required this.name,
    required this.statistics,
    required this.edit,
  });

  final Widget avatar, name, statistics, edit;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, area) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final wide = area.maxWidth >= 720 * scale.clamp(1, 1.45);
      final inlineEdit = area.maxWidth >= 428 * scale.clamp(1, 1.45);
      final identity = Row(
        spacing: 16,
        children: [
          avatar,
          Expanded(child: name),
        ],
      );
      if (wide) {
        return Row(
          spacing: 18,
          children: [
            Expanded(flex: 5, child: identity),
            Expanded(flex: 7, child: statistics),
            edit,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (inlineEdit)
            Row(
              spacing: 12,
              children: [
                Expanded(child: identity),
                edit,
              ],
            )
          else
            identity,
          statistics,
          if (!inlineEdit)
            Align(alignment: AlignmentDirectional.centerEnd, child: edit),
        ],
      );
    },
  );
}

/// Both groups stay on the profile page. Their rows launch the same account
/// and platform destinations used by the mobile profile.
class _DesktopProfileServices extends ConsumerWidget {
  const _DesktopProfileServices({
    required this.signedIn,
    required this.netease,
    required this.onSign,
    this.kugou,
  });
  final bool signedIn, netease;
  final PlatformSession? kugou;
  final VoidCallback onSign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const accountCategories = {'账号与安全', '消息中心', '会员与云贝'};
    Widget group(
      String title,
      IconData icon,
      List<Widget> entries, {
      required bool fillHeight,
    }) => DesktopGlass(
      radius: 15,
      lens: false,
      tint: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            leading: Icon(icon, size: 19),
            title: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
          const Divider(height: 1),
          // Each child owns its full hit area up to the next row, even
          // when the two groups contain different numbers of entries.
          for (var index = 0; index < entries.length; index++) ...[
            if (kugou != null && index > 0)
              const Divider(height: 1, indent: 52, endIndent: 16),
            if (fillHeight) Expanded(child: entries[index]) else entries[index],
          ],
        ],
      ),
    );
    Widget entry(String name, IconData icon, VoidCallback? action) =>
        DesktopProfileServiceRow(title: name, icon: icon, onTap: action);
    Widget catalogRows(
      Widget Function(List<Widget>) builder, {
      Set<String>? categories,
      Set<String> excludedCategories = const {},
    }) => netease
        ? NeteaseFullNavigation(
            tab: '我的',
            categories: categories,
            excludedCategories: excludedCategories,
            desktopRows: true,
            rowsBuilder: builder,
          )
        : builder(const []);

    return catalogRows(
      categories: accountCategories,
      (accountRows) => catalogRows(
        excludedCategories: const {...accountCategories, '音乐云盘', '兼容信息'},
        (musicRows) => LayoutBuilder(
          builder: (context, area) {
            final sideBySide = area.maxWidth >= 600;
            final account = group('账号与通知', CupertinoIcons.bell, [
              ...accountRows,
              if (kugou case final owner?)
                for (final (label, icon, page) in kugouSocialDestinations(
                  owner,
                ))
                  DesktopProfileServiceRow(
                    title: label,
                    icon: icon,
                    trailing: page is KugouMessageCenter
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              KugouMessageShortcutBadge(owner),
                              const Icon(
                                CupertinoIcons.chevron_right,
                                size: 16,
                              ),
                            ],
                          )
                        : null,
                    onTap: () => openKugouSocialPage(context, page),
                  ),
              entry(
                netease ? '签到' : '签到与会员',
                CupertinoIcons.calendar,
                signedIn ? onSign : null,
              ),
            ], fillHeight: sideBySide);
            final music = group('音乐与设备', CupertinoIcons.music_note_2, [
              if (netease && signedIn)
                entry(
                  '音乐云盘',
                  CupertinoIcons.cloud,
                  () => openNeteaseFeed(context, NeteaseFeed.cloud),
                ),
              entry(
                '下载管理',
                CupertinoIcons.arrow_down_to_line,
                () => openAudioDownloads(context, downloadedOnly: true),
              ),
              if (kugou != null) ...[
                entry(
                  '本地音乐',
                  CupertinoIcons.folder,
                  () => context.push('/music/local'),
                ),
                entry('音效', CupertinoIcons.slider_horizontal_3, () {
                  openKugouSocialPage(context, const MusicEffectsPage());
                }),
                entry('音频输出', CupertinoIcons.speaker_2, () {
                  showPlayerOutputDialog(context, ref);
                }),
              ],
              ...musicRows,
            ], fillHeight: sideBySide);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                if (kugou == null)
                  Text('账户与服务', style: Theme.of(context).textTheme.titleLarge),
                if (sideBySide)
                  IntrinsicHeight(
                    child: Row(
                      key: const ValueKey('desktop-profile-service-columns'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 18,
                      children: [
                        Expanded(child: account),
                        Expanded(child: music),
                      ],
                    ),
                  )
                else ...[
                  account,
                  music,
                ],
              ],
            );
          },
        ),
      ),
    );
  }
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
  Widget _desktop(BuildContext context) {
    final entries = [
      (
        '最近播放',
        CupertinoIcons.clock,
        () => context.push('/music/library?view=recent'),
      ),
      (
        '已下载',
        CupertinoIcons.arrow_down_circle,
        () => openAudioDownloads(context, downloadedOnly: true),
      ),
      (
        netease ? '签到' : '签到与会员',
        CupertinoIcons.calendar,
        signedIn && !signing ? onSign : null,
      ),
      if (netease)
        (
          '会员',
          CupertinoIcons.star,
          signedIn
              ? () => Navigator.of(
                  context,
                ).push(betaContentRoute<void>(const NeteaseMembershipPage()))
              : null,
        ),
    ];
    return DesktopGlass(
      radius: 15,
      tint: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Column(
        children: [
          for (final (index, entry) in entries.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 14, endIndent: 14),
            ListTile(
              dense: true,
              minTileHeight: 41,
              enabled: entry.$3 != null,
              onTap: entry.$3 == null ? null : () => entry.$3!(),
              leading: Icon(entry.$2, size: 18),
              title: Text(entry.$1),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 13),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? _desktop(context)
      : Padding(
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
                            betaContentRoute<void>(
                              const NeteaseMembershipPage(),
                            ),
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
