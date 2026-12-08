import '../../themes/theme_pack/theme_pack.dart';
import '../../../shared/widgets/playback_rhythm_glyph.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../../app/windows/desktop_glass.dart';
import '../../../shared/widgets/beta_content_reveal.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import 'package:flutter/cupertino.dart';
import '../../../core/haptics/app_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../themes/beta_appearance.dart';
import '../domain/platform_audio_quality.dart';
import '../domain/membership_badge.dart';
import '../platform_quality_providers.dart';
import 'platform_feedback.dart';
import '../data/playback_quality_catalog.dart';
import '../membership_badge_provider.dart';
import '../netease/together/netease_together_rights.dart';
import '../netease/netease_membership_prompt.dart';
import '../../themes/music_typography.dart';

class _QualitySelection {
  const _QualitySelection(this.trackId, this.tier, this.catalog);
  final String trackId;
  final PlatformAudioQuality tier;
  final VerifiedPlaybackQualities? catalog;
}

String _qualityDescription(PlatformAudioQuality tier) {
  if (isWindowsDesktop) {
    if (tier == PlatformAudioQuality.vivid) {
      return 'Audio Vivid · Windows PCM 播放';
    }
    if (tier == PlatformAudioQuality.dolby) return 'Dolby · Windows PCM 播放';
  }
  return tier.neteaseQualityDescription;
}

/// A retry must refresh resource metadata as well as the verified stream list;
/// otherwise rebuilding the outer provider can reuse its dependency's error.
void _reloadQualities(WidgetRef ref, Track track) {
  ref.invalidate(platformSongQualitiesProvider(track.id));
  ref.invalidate(platformPlaybackQualitiesProvider(track));
  if (playbackAudioOrigin(track)?.isNetease == true) {
    ref.invalidate(neteaseOfficialMembershipProvider);
  }
}

/// A missing full stream is not proof of a missing subscription. Only a fresh,
/// confirmed non-member snapshot may suggest purchasing official membership.
Future<void> _unavailableNeteaseQuality(
  BuildContext context,
  WidgetRef ref,
  Track track,
  PlatformAudioQuality tier,
) async {
  try {
    ref.invalidate(neteaseOfficialMembershipProvider);
    final membership = await ref.read(neteaseOfficialMembershipProvider.future);
    if (!context.mounted || ref.read(currentTrackProvider).id != track.id) {
      return;
    }
    if (membership != null &&
        (membership.tier == null ||
            membership.tier == MembershipBadgeTier.musicPackage) &&
        tier.neteaseVipQuality) {
      await showNeteaseOfficialMembershipPrompt(context);
      return;
    }
    showMusicNotice(
      context,
      icon: CupertinoIcons.info,
      title: membership == null ? '请登录此音源的网易云账号后重试' : '网易云暂未提供此歌曲的该档音质',
      message: '',
    );
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

/// The live dialog follows song changes. A returned selection is bound to its
/// recording, so closing it cannot accidentally change a newly playing song.
Future<void> showPlatformQualityPicker(
  BuildContext context,
  WidgetRef ref,
) async {
  final selected = await showBetaGlassDialog<_QualitySelection>(
    context: context,
    builder: (_) => const _QualityDialog(),
  );
  if (selected == null ||
      !context.mounted ||
      ref.read(currentTrackProvider).id != selected.trackId ||
      (selected.catalog == null && !ref.read(neteaseTogetherLimitedProvider))) {
    return;
  }
  try {
    final applied = await ref
        .read(platformQualityProvider.notifier)
        .select(selected.tier, catalog: selected.catalog);
    if (!context.mounted) return;
    final handler = ref.read(audioHandlerProvider);
    final updated = handler.trackForId(handler.mediaItem.value?.id ?? '');
    if (updated == null) return;
    final actual = PlatformAudioQuality.fromCode(updated.playbackQuality);
    showMusicNotice(
      context,
      icon: CupertinoIcons.waveform,
      title: !applied
          ? '本次切换已取消，请重试'
          : updated.isPreview
          ? '平台当前提供试听片段'
          : actual == null
          ? '已切换音源，音质待平台确认'
          : '已切换为${playbackAudioOrigin(updated)?.isNetease == true ? actual.neteaseLabel : actual.label}',
      message: '',
    );
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

class _QualityDialog extends ConsumerWidget {
  const _QualityDialog();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    final switching = ref.watch(
      platformQualityProvider.select((s) => s.switching),
    );
    final limited =
        track.source == TrackSource.netease &&
        ref.watch(neteaseTogetherLimitedProvider);
    final supported =
        !track.hasLocalAudio &&
        ((track.source == TrackSource.kugou && track.id.startsWith('kugou_')) ||
            (track.source == TrackSource.netease &&
                track.id.startsWith('netease_')));
    final actual = PlatformAudioQuality.fromCode(track.playbackQuality);
    final origin = playbackAudioOrigin(track);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final bikini = hasBikiniTheme(context);
    final ink = bikini
        ? colors.onSurface
        : (dark ? Colors.white : const Color(0xFF202024));
    final accent = bikini
        ? colors.primary
        : BetaAppearance.accent(colors.brightness);
    final qualities = supported && !limited
        ? ref.watch(platformPlaybackQualitiesProvider(track))
        : null;
    return Dialog(
      key: const ValueKey('apple-quality-picker'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: BetaGlassMenuSurface(
          radius: 30,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '音质选择',
                  style: TextStyle(
                    color: ink,
                    fontSize: MusicTypography.sectionTitleSize,
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                const SizedBox(height: 18),
                if (limited) ...[
                  Text(
                    '房间按非会员权限播放，选择后检测此歌曲是否支持该音质。',
                    style: TextStyle(color: ink),
                  ),
                  const SizedBox(height: 8),
                  for (final tier
                      in PlatformAudioQuality.neteaseOrder.reversed.where(
                        togetherFreeQuality,
                      ))
                    ListTile(
                      key: ValueKey('quality-option-${tier.code}'),
                      title: Text(
                        tier.neteaseLabel,
                        style: TextStyle(color: ink),
                      ),
                      trailing: tier == actual
                          ? Icon(CupertinoIcons.check_mark, color: accent)
                          : null,
                      enabled: !switching,
                      onTap: () => Navigator.of(
                        context,
                      ).pop(_QualitySelection(track.id, tier, null)),
                    ),
                ] else if (origin != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      origin.isNetease
                          ? '网易云官方 · 按当前歌曲与账号权益提供'
                          : qualities?.value?.verifyOnSelection == true
                          ? '${origin.adapter} · 选择时确认该档音质'
                          : '${origin.adapter} · 仅显示已确认可用的音质',
                      style: TextStyle(
                        color: ink,
                        fontSize: MusicTypography.captionSize,
                      ),
                    ),
                  ),
                if (qualities != null)
                  AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 280),
                    alignment: Alignment.topCenter,
                    child: qualities.when(
                      loading: () => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CupertinoActivityIndicator()),
                      ),
                      error: (_, _) => Column(
                        children: [
                          Text('暂未获取到歌曲音质信息', style: TextStyle(color: ink)),
                          TextButton(
                            onPressed: () => _reloadQualities(ref, track),
                            child: const Text('重新加载'),
                          ),
                        ],
                      ),
                      data: (available) => BetaContentReveal(
                        key: ValueKey('quality-catalog-${track.id}'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final quality
                                in (origin?.isNetease == true
                                        ? PlatformAudioQuality
                                              .neteaseOrder
                                              .reversed
                                        : PlatformAudioQuality.values.where(
                                            (q) => !q.neteaseOnly,
                                          ))
                                    .where(available.candidates.contains))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Material(
                                  color: actual == quality
                                      ? accent.withValues(alpha: .18)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(17),
                                  clipBehavior: Clip.antiAlias,
                                  child: ListTile(
                                    key: ValueKey(
                                      'quality-option-${quality.code}',
                                    ),
                                    minVerticalPadding: 10,
                                    title: Text(
                                      origin?.isNetease == true
                                          ? quality.neteaseQualityLabel
                                          : quality.label,
                                      style: TextStyle(
                                        color: actual == quality ? accent : ink,
                                        fontSize: MusicTypography.bodySize,
                                        fontWeight: actual == quality
                                            ? MusicTypography.titleWeight
                                            : MusicTypography.bodyWeight,
                                      ),
                                    ),
                                    subtitle: origin?.isNetease == true
                                        ? Text(
                                            '${_qualityDescription(quality)}${available.canSelect(quality) ? '' : ' · 暂不可用'}',
                                            style: TextStyle(
                                              color: ink.withValues(alpha: .7),
                                            ),
                                          )
                                        : null,
                                    trailing: actual == quality
                                        ? Icon(
                                            CupertinoIcons.check_mark,
                                            color: accent,
                                            size: 20,
                                          )
                                        : available.canSelect(quality)
                                        ? null
                                        : Icon(
                                            CupertinoIcons.lock,
                                            color: ink.withValues(alpha: .65),
                                            size: 18,
                                          ),
                                    onTap: switching
                                        ? null
                                        : !available.canSelect(quality)
                                        ? () => _unavailableNeteaseQuality(
                                            context,
                                            ref,
                                            track,
                                            quality,
                                          )
                                        : () => Navigator.pop(
                                            context,
                                            _QualitySelection(
                                              track.id,
                                              quality,
                                              available,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            if (!available.candidates.any(available.canSelect))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: Text(
                                  '当前音源暂无已确认可切换的档位',
                                  style: TextStyle(color: ink),
                                ),
                              ),
                            TextButton(
                              onPressed: switching
                                  ? null
                                  : () => _reloadQualities(ref, track),
                              child: const Text('重新检测可用音质'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (!supported && !limited) ...[
                  const SizedBox(height: 12),
                  Text(
                    '当前音源不支持在线音质切换',
                    style: TextStyle(
                      color: ink.withValues(alpha: .65),
                      fontSize: MusicTypography.captionSize,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PlatformQualityButton extends ConsumerWidget {
  const PlatformQualityButton({
    this.inline = false,
    this.compact = false,
    this.badge = false,
    this.desktopPill = false,
    this.ink,
    super.key,
  });
  final bool inline, compact, badge, desktopPill;
  final Color? ink;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider);
    final origin = playbackAudioOrigin(track);
    if (desktopPill &&
        isWindowsDesktop &&
        ((track.id.startsWith('netease_') && origin?.isNetease == true) ||
            (track.id.startsWith('kugou_') &&
                origin?.adapter == AudioOrigin.kugou))) {
      // Prime the lightweight recording catalogue while the badge is visible.
      // The badge itself does not request playback URLs.
      ref.watch(platformSongQualitiesProvider(track.id));
    }
    // In a room the visible tier comes from the actual track. Resolve the
    // platform preference only on interaction, not during room recovery.
    final switching = !compact && ref.watch(platformQualityProvider).switching;
    final actual = PlatformAudioQuality.fromCode(track.playbackQuality);
    final label = switching
        ? '切换中'
        : track.isPreview
        ? '试听'
        : (origin?.isNetease == true ? actual?.neteaseLabel : actual?.label) ??
              '音质';
    if (desktopPill) {
      return DesktopGlass.playerControl(
        radius: 21,
        child: TextButton.icon(
          key: const ValueKey('player-actual-quality-badge'),
          onPressed: switching
              ? null
              : () => showPlatformQualityPicker(context, ref),
          style: TextButton.styleFrom(
            foregroundColor: ink,
            overlayColor: const Color(0x1AFFFFFF),
            padding: const EdgeInsets.symmetric(horizontal: 13),
          ),
          icon: PlaybackRhythmGlyph(
            key: const ValueKey('player-quality-waveform'),
            color: ink,
          ),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Flexible(
                child: Text(
                  label == '音质' ? label : '音质 · $label',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(CupertinoIcons.chevron_right, size: 12),
            ],
          ),
        ),
      );
    }
    if (badge) {
      return BetaGlassButton(
        key: const ValueKey('player-actual-quality-badge'),
        label: '音质，$label',
        themeSurface: true,
        height: 34,
        horizontalPadding: 10,
        borderRadius: 10,
        overArtwork: !hasBikiniTheme(context),
        onPressed: switching
            ? null
            : () => showPlatformQualityPicker(context, ref),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlaybackRhythmGlyph(
              key: const ValueKey('player-quality-waveform'),
              color: ink,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: MusicTypography.smallCaptionSize,
                  fontWeight: MusicTypography.titleWeight,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (compact) {
      return TextButton(
        key: const ValueKey('player-quality-button'),
        onPressed: () {
          if (ref.read(platformQualityProvider).switching) return;
          appHaptic(context, AppHapticEvent.selection);
          showPlatformQualityPicker(context, ref);
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            const Icon(CupertinoIcons.chevron_down, size: 11),
          ],
        ),
      );
    }
    return CupertinoButton(
      key: const ValueKey('player-quality-button'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      minimumSize: const Size(64, 48),
      onPressed: switching
          ? null
          : () {
              appHaptic(context, AppHapticEvent.selection);
              showPlatformQualityPicker(context, ref);
            },
      child: inline
          ? Semantics(
              label: '音质，$label',
              child: const Icon(
                CupertinoIcons.hifispeaker_fill,
                size: 25,
                color: Colors.white70,
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  CupertinoIcons.music_note,
                  size: 18,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: MusicTypography.subheadlineSize,
                  ),
                ),
              ],
            ),
    );
  }
}
