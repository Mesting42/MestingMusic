import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../data/kugou_singer_follow.dart';
import '../data/kugou_official_api.dart';
import '../data/kugou_social_repository.dart';
import '../data/song_menu_details.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_feedback.dart';

/// Shared, account-bound catalogue lookup. Changing songs or credentials retires
/// the old request before its results can be used by the follow action.
final kugouSongArtistsProvider = FutureProvider.autoDispose
    .family<List<SongMenuPerson>, Track>((ref, track) async {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner == null || owner.platform != MusicPlatform.kugou) {
        return const [];
      }
      final api = ref.watch(musicPlatformApiProvider);
      final details =
          await SongMenuDetailsRepository(
            netease: (_, _) => throw StateError('Expected Kugou catalogue'),
            kugou: (path, query) => api.get(
              path,
              query: query.map((key, value) => MapEntry(key, '$value')),
              expectedSession: owner,
            ),
          ).load(
            track,
            previous: SongMenuDetails.local(track),
            only: SongDetailsSection.catalogue,
          );
      final artists = details.artists
          .where((artist) => artist.id.isNotEmpty)
          .toList();
      if (artists.isEmpty) {
        throw const KugouOfficialException('歌曲的歌手资料读取未完成，请稍后重试');
      }
      return artists;
    }, retry: (_, _) => null);

final kugouSingerFollowingProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, singerId) async {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner == null || owner.platform != MusicPlatform.kugou) return false;
      final repository = KugouSingerFollowRepository(
        ref.watch(kugouSocialRepositoryProvider).api,
      );
      return repository.read(owner, singerId);
    }, retry: (_, _) => null);

class KugouSongArtistFollow extends ConsumerStatefulWidget {
  const KugouSongArtistFollow({
    required this.track,
    this.foreground,
    super.key,
  });
  final Track track;
  final Color? foreground;

  @override
  ConsumerState<KugouSongArtistFollow> createState() =>
      _KugouSongArtistFollowState();
}

class _KugouSongArtistFollowState extends ConsumerState<KugouSongArtistFollow> {
  bool _opening = false;
  int _epoch = 0;

  @override
  void didUpdateWidget(covariant KugouSongArtistFollow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track != widget.track) {
      _epoch++;
      _opening = false;
    }
  }

  Future<void> _openArtists() async {
    if (_opening) return;
    final epoch = ++_epoch;
    final provider = kugouSongArtistsProvider(widget.track);
    final owner = ref.read(platformAccountProvider).value;
    bool current() =>
        mounted &&
        epoch == _epoch &&
        identical(ref.read(platformAccountProvider).value, owner);
    setState(() => _opening = true);
    try {
      final artists = await (ref.read(provider).hasError
          ? ref.refresh(provider.future)
          : ref.read(provider.future));
      if (!mounted || !current() || artists.isEmpty) return;
      await showLiquidGlassBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final artist in artists)
                ListTile(
                  title: Text(artist.name),
                  trailing: KugouSingerFollowButton(
                    artist.id,
                    key: ValueKey(artist.id),
                  ),
                ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted && current()) showPlatformFailure(context, error);
    } finally {
      if (mounted && epoch == _epoch) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final artists = ref.watch(kugouSongArtistsProvider(widget.track));
    // This is background enrichment, not a failed user action. A failed lookup
    // stays retryable; only an explicit action presents failure feedback.
    return Row(
      children: [
        Flexible(
          child: Text(
            widget.track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: widget.foreground),
          ),
        ),
        const SizedBox(width: 6),
        if (artists.value case final values? when values.length == 1)
          KugouSingerFollowButton(
            values.single.id,
            foreground: widget.foreground,
            key: ValueKey(values.single.id),
          )
        else
          TextButton(
            style: TextButton.styleFrom(foregroundColor: widget.foreground),
            key: const ValueKey('kugou-room-artist-follow'),
            onPressed: artists.isLoading || _opening ? null : _openArtists,
            child: const Text('关注'),
          ),
      ],
    );
  }
}

class KugouSingerFollowButton extends ConsumerStatefulWidget {
  const KugouSingerFollowButton(this.id, {this.foreground, super.key});
  final String id;
  final Color? foreground;

  @override
  ConsumerState<KugouSingerFollowButton> createState() =>
      KugouSingerFollowButtonState();
}

class KugouSingerFollowButtonState
    extends ConsumerState<KugouSingerFollowButton> {
  bool _busy = false;

  Future<bool?> _retryRead() async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      return await ref.refresh(kugouSingerFollowingProvider(widget.id).future);
    } catch (error) {
      if (mounted) showPlatformFailure(context, error);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setFollowing(bool desired) async {
    final owner = ref.read(platformAccountProvider).value;
    if (owner == null || _busy) return;
    final id = widget.id;
    final api = ref.read(kugouSocialRepositoryProvider).api;
    setState(() => _busy = true);
    try {
      // Recheck after a lost write response before submitting another follow.
      // The platform may already have applied the first request.
      final repository = KugouSingerFollowRepository(api);
      final following = await repository.read(owner, id);
      if (following != desired) {
        await repository.setFollowing(owner, id, desired);
      }
      if (!mounted) return;
      ref.invalidate(kugouSingerFollowingProvider(id));
    } catch (error) {
      if (mounted) {
        ref.invalidate(kugouSingerFollowingProvider(id));
        showPlatformFailure(context, error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final following = ref.watch(kugouSingerFollowingProvider(widget.id));
    return TextButton(
      key: const ValueKey('kugou-room-artist-follow'),
      style: TextButton.styleFrom(foregroundColor: widget.foreground),
      onPressed: _busy || following.isLoading
          ? null
          : following.hasError
          ? _retryRead
          : () => _setFollowing(following.value != true),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            following.hasError
                ? '重试'
                : following.value == true
                ? '已关注'
                : '关注',
          ),
          if (_busy || following.isLoading) ...[
            const SizedBox(width: 4),
            const SizedBox.square(
              dimension: 12,
              child: CupertinoActivityIndicator(radius: 6),
            ),
          ],
        ],
      ),
    );
  }
}
