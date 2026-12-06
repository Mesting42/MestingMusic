import 'package:flutter/material.dart';

import '../../../app/windows/desktop_window_chrome.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../data/kugou_social_repository.dart';
import '../domain/platform_session.dart';
import '../domain/kugou_profile_background.dart';
import 'kugou_profile_background.dart';
import 'platform_avatar.dart';

class KugouProfileMasthead extends StatelessWidget {
  const KugouProfileMasthead({
    required this.user,
    required this.profile,
    required this.actions,
    this.pendant = '',
    this.background = const KugouProfileBackground(),
    this.onCount,
    super.key,
  });

  final KugouContact user;
  final KugouSocialProfile? profile;
  final List<Widget> actions;
  final String pendant;
  final KugouProfileBackground background;
  final ValueChanged<KugouContacts>? onCount;

  @override
  Widget build(BuildContext context) {
    final fields = profile?.fields ?? const <String, dynamic>{};
    final visible = '${fields['visible']}' != '0';
    final cover = visible
        ? PlatformSession.picture(fields['bg_pic']).isNotEmpty
              ? PlatformSession.picture(fields['bg_pic'])
              : PlatformSession.picture(fields['static_pic'])
        : '';
    final accent = visible && (user.vipType ?? 0) > 0;
    final scheme = Theme.of(context).colorScheme;
    final hasBackground =
        cover.isNotEmpty ||
        visible && (background.image.isNotEmpty || background.video.isNotEmpty);
    final foreground = hasBackground ? Colors.white : scheme.onSurface;
    final details = {
      for (final key in ['city', 'loc', 'province'])
        if (fields[key] case final String value when value.trim().isNotEmpty)
          value.trim(),
      if (user.gender == 1) '男',
      if (user.gender == 0) '女',
      if (user.grade case final grade? when grade > 0) 'Lv.$grade',
      if (fields['occupation'] case final String text
          when text.trim().isNotEmpty)
        text.trim(),
      if (fields['hobby'] case final String text when text.trim().isNotEmpty)
        text.trim(),
    };
    final stats = visible
        ? _counts(fields)
        : const <(int, String, KugouContacts)>[];
    final vipLabel = [
      fields['vip_name'],
      fields['vip_text'],
    ].whereType<String>().where((value) => value.trim().isNotEmpty).firstOrNull;

    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: hasBackground
                  ? const Color(0xff222733)
                  : scheme.surfaceContainerHigh,
              child: !hasBackground
                  ? null
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        KugouProfileBackgroundView(
                          media: background,
                          fallback: cover,
                          owner: user.id,
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x8c000000), Color(0xc0000000)],
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              MediaQuery.paddingOf(context).top + 8,
              16,
              18,
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The masthead scrolls with its artwork and can draw under
                  // the desktop caption. Move just the back button.
                  Padding(
                    padding: EdgeInsets.only(
                      left: DesktopWindowChrome.toolbarLeadingInsetOf(context),
                    ),
                    child: BetaGlassBackButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      SizedBox.square(
                        dimension: 76,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Center(
                              child: PlatformAvatar(url: user.avatar, size: 60),
                            ),
                            if (visible && pendant.isNotEmpty)
                              ArtworkImage(
                                uri: pendant,
                                fit: BoxFit.contain,
                                frameOwner: 'kugou-profile-pendant:${user.id}',
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              user.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            if (accent)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0xff2c2017),
                                  border: Border.all(
                                    color: const Color(0xffb4864e),
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    vipLabel ?? 'VIP',
                                    style: const TextStyle(
                                      color: Color(0xffffd49b),
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (visible && user.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(user.subtitle),
                  ],
                  if (visible && details.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [for (final detail in details) Text(detail)],
                    ),
                  ],
                  if (stats.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 14,
                      runSpacing: 5,
                      children: [
                        for (final (value, label, group) in stats)
                          InkWell(
                            onTap:
                                onCount == null ||
                                    group == KugouContacts.visitors
                                ? null
                                : () => onCount!(group),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$value',
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    TextSpan(text: ' $label'),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        for (final (index, action) in actions.indexed) ...[
                          if (index > 0) const SizedBox(width: 8),
                          Expanded(child: action),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static List<(int, String, KugouContacts)> _counts(
    Map<String, dynamic> fields,
  ) => [
    for (final (key, label, group) in const [
      ('fans', '粉丝', KugouContacts.fans),
      ('follows', '关注', KugouContacts.following),
      ('visitors', '访客', KugouContacts.visitors),
    ])
      // GuestHeadDelegate displays hvisitors in the modern profile. Keep the
      // older visitors field as a fallback for previously cached responses.
      // List privacy controls entry to a list. It must not erase a count which
      // the visible profile already returned, as GuestHeadDelegate confirms.
      if (int.tryParse(
            '${key == 'visitors' ? fields['hvisitors'] ?? fields[key] : fields[key]}',
          )
          case final count? when count >= 0)
        (count, label, group),
  ];
}

class KugouProfileEmpty extends StatelessWidget {
  const KugouProfileEmpty({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 68, 16, 56),
    child: Column(
      children: [
        Image.asset(
          'assets/images/kugou-report-empty.png',
          width: 144,
          height: 144,
          excludeFromSemantics: true,
        ),
        const SizedBox(height: 22),
        Text('暂无数据', style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
  );
}
