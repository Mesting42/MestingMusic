import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../data/kugou_official_effect_catalog.dart';
import '../data/kugou_effect_trial_repository.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../kugou_official_pcm_providers.dart';
import 'platform_design.dart';

final _trialSnapshotProvider =
    FutureProvider.autoDispose<KugouEffectTrialSnapshot?>((ref) {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner?.platform != MusicPlatform.kugou ||
          owner!.kugouStandardToken.isEmpty) {
        return null;
      }
      return ref.watch(kugouEffectTrialRepositoryProvider).list(owner);
    });

class KugouEffectArtwork extends StatelessWidget {
  const KugouEffectArtwork(this.uri, {this.size = 44, super.key});
  final String uri;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final officialGlyph = uri.startsWith('assets/images/kugou_effects/');
    final background = officialGlyph
        ? Color.alphaBlend(
            colors.primary.withValues(alpha: .14),
            colors.surface,
          )
        : colors.surfaceContainerHighest;
    final contrast = _contrast(colors.primary, background);
    final ink = contrast >= 4.5 ? colors.primary : colors.onSurface;
    final size = this.size - 12;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: officialGlyph
            // These assets are verified transparent line art. Color only
            // their alpha mask, leaving community covers in their own colors.
            ? Image.asset(
                uri,
                width: size,
                height: size,
                fit: BoxFit.contain,
                color: ink,
                colorBlendMode: BlendMode.srcIn,
                excludeFromSemantics: true,
              )
            : uri.isEmpty
            ? SizedBox.square(
                dimension: size,
                child: const Icon(CupertinoIcons.waveform),
              )
            : ArtworkImage(
                uri: uri,
                width: size,
                height: size,
                fit: BoxFit.contain,
              ),
      ),
    );
  }

  static double _contrast(Color ink, Color paper) {
    final first = ink.computeLuminance() + .05;
    final second = paper.computeLuminance() + .05;
    return first > second ? first / second : second / first;
  }
}

class KugouEffectInfoPage extends StatelessWidget {
  const KugouEffectInfoPage(this.effect, {super.key});
  final KugouOfficialEffectInfo effect;

  @override
  Widget build(BuildContext context) => PlatformPageFrame(
    settingsPage: true,
    title: effect.name,
    child: ListView(
      padding: BetaContentInsets.musicPaddingOf(
        context,
        const EdgeInsets.all(16),
      ),
      children: [
        PlatformPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KugouEffectArtwork(effect.icon, size: 60),
              if (effect.description.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(effect.description),
              ],
              const SizedBox(height: 14),
              if (effect.trialType == 1 &&
                  kugouSupportedPcmEffectIds.contains(effect.id))
                _OfficialPcmControls(effect)
              else
                const Text('当前版本暂不支持应用这款官方音效。'),
              // These verified free recipes use the official PCM bridge. The
              // account trial banner under their controls would incorrectly
              // imply that playback depends on a server trial grant.
              if (effect.trialType case final type?
                  when type != 1 ||
                      effect.id == 'A17' ||
                      effect.id == 'A18' ||
                      !kugouSupportedPcmEffectIds.contains(effect.id)) ...[
                const SizedBox(height: 12),
                _EffectTrialStatus((id: effect.id, type: type)),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _OfficialPcmControls extends ConsumerWidget {
  const _OfficialPcmControls(this.effect);
  final KugouOfficialEffectInfo effect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(platformAccountProvider).value;
    if (owner?.platform != MusicPlatform.kugou) {
      return const Text('登录酷狗后可使用这款音效。');
    }
    if (isWindowsDesktop && kugouLicensedPcmEffectIds.contains(effect.id)) {
      return const Text('这款音效暂未接入 Windows 播放。');
    }
    if (kugouLicensedPcmEffectIds.contains(effect.id) &&
        owner!.kugouStandardToken.isEmpty) {
      return const Text('补充酷狗主版授权后可核对这款音效的账号权益。');
    }
    final controller = ref.watch(kugouOfficialPcmProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final selected = controller.selectedId == effect.id;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isWindowsDesktop) const Text('播放使用 Windows 独立音效'),
            if (controller.failure case final failure?) Text(failure),
            if (selected && controller.failure == null)
              Text(controller.processing ? '正在处理音乐声音' : '已选择，播放音乐时应用'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: controller.busy
                  ? null
                  : () => controller.select(effect.id),
              child: Text(
                controller.busy
                    ? '正在应用…'
                    : selected
                    ? '重新应用'
                    : '使用音效',
              ),
            ),
            if (selected)
              TextButton(
                onPressed: controller.busy
                    ? null
                    : () => controller.select(null),
                child: const Text('关闭音效'),
              ),
          ],
        );
      },
    );
  }
}

/// Read-only until the same effect can actually process audio. Viewing an
/// effect must never consume a limited trial on the user's account.
class _EffectTrialStatus extends ConsumerWidget {
  const _EffectTrialStatus(this.effect);
  final KugouEffectSoundKey effect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(platformAccountProvider).value;
    if (owner?.platform != MusicPlatform.kugou ||
        owner!.kugouStandardToken.isEmpty) {
      return const Text('补充酷狗主版授权后可查看账号试听状态。');
    }
    return ref
        .watch(_trialSnapshotProvider)
        .when(
          skipLoadingOnReload: false,
          loading: () => const Text('正在读取酷狗试听状态…'),
          error: (_, _) => TextButton(
            onPressed: () => ref.invalidate(_trialSnapshotProvider),
            child: const Text('试听状态读取失败，重试'),
          ),
          data: (snapshot) {
            final status = snapshot?.forSound(effect, now: DateTime.now());
            if ((effect == kugouOfficialEffectSoundKey('A17') ||
                    effect == kugouOfficialEffectSoundKey('A18')) &&
                status?.phase == KugouEffectTrialPhase.claimable &&
                status?.activity != null) {
              final controller = ref.watch(kugouOfficialPcmProvider);
              return ListenableBuilder(
                listenable: controller,
                builder: (context, _) => TextButton(
                  onPressed: controller.busy
                      ? null
                      : () async {
                          await controller.select(
                            effect.id,
                            trial: status!.activity,
                          );
                          if (context.mounted) {
                            ref.invalidate(_trialSnapshotProvider);
                          }
                        },
                  child: const Text('领取试听并使用'),
                ),
              );
            }
            return Text(switch (status?.phase) {
              KugouEffectTrialPhase.active => '该账号的酷狗试听有效',
              KugouEffectTrialPhase.claimable => '酷狗有可领取的试听活动',
              KugouEffectTrialPhase.expired => '该账号的酷狗试听已过期',
              KugouEffectTrialPhase.unavailable => '酷狗暂无可用试听活动',
              _ => '暂未确认该账号的试听状态',
            });
          },
        );
  }
}
