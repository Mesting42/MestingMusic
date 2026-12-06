import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../music_platform_providers.dart';
import 'fallback/lx_source_catalog.dart';

/// Explicit adapters include the retained Concept login and anonymous sources.
/// A manual choice is scoped to this account/session and recording.
enum NeteaseTrackSource {
  automatic('自动', null),
  official('网易云官方', null),
  accountKugou('酷狗概念版账号', '酷狗概念版账号'),
  kugou('酷狗公开音源', '酷狗公开音源'),
  kuwo('酷我公开音源', '酷我公开音源'),
  bilibili('B站音频', 'B站音频'),
  bilivideo('B站视频音轨', 'B站视频音轨'),
  bugpk('BugPk', 'BugPk · 网易云同曲'),
  lxChangqing('长青 · changqing', 'LX · changqing', LxMusicSource.changqing),
  lxFish('Fish · fish', 'LX · fish', LxMusicSource.fish),
  lxHelloworld(
    'HelloWorld · helloworld',
    'LX · helloworld',
    LxMusicSource.helloworld,
  ),
  lxHuanyin('幻音 · huanyin', 'LX · huanyin', LxMusicSource.huanyin),
  lxHuibq('Huibq · huibq', 'LX · huibq', LxMusicSource.huibq),
  lxHyw('HYW · hyw', 'LX · hyw', LxMusicSource.hyw),
  lxJiexiang('杰翔 · jiexiang', 'LX · jiexiang', LxMusicSource.jiexiang),
  lxLx('LX · lx', 'LX · lx', LxMusicSource.lx),
  lxQdy('全豆要 · qdy', 'LX · qdy', LxMusicSource.qdy),
  lxXinghai('星海 · xinghai', 'LX · xinghai', LxMusicSource.xinghai),
  lxYuningxi('玉宁熙 · yuningxi', 'LX · yuningxi', LxMusicSource.yuningxi);

  const NeteaseTrackSource(this.label, this.adapter, [this.lx]);
  final String label;
  final String? adapter;
  final LxMusicSource? lx;
}

final neteaseTrackSourcesProvider =
    NotifierProvider<NeteaseTrackSources, NeteaseTrackSourceChoices>(
      NeteaseTrackSources.new,
    );

/// Each choice is a separate attempt so an earlier failed switch cannot undo
/// a newer selection of the same adapter.
class NeteaseTrackSourceChoice {
  const NeteaseTrackSourceChoice(this.trackId, this.source);

  final String trackId;
  final NeteaseTrackSource source;
}

class NeteaseTrackSourceChoices {
  const NeteaseTrackSourceChoices([this._remembered = const {}, this._active]);

  final Map<String, NeteaseTrackSourceChoice> _remembered;
  final NeteaseTrackSourceChoice? _active;

  NeteaseTrackSource forPlayback(
    String trackId, {
    required bool officialByDefault,
  }) {
    if (!officialByDefault) {
      return _remembered[trackId]?.source ?? NeteaseTrackSource.automatic;
    }
    final active = _active;
    if (active != null &&
        active.trackId == trackId &&
        active.source != NeteaseTrackSource.automatic) {
      return active.source;
    }
    return NeteaseTrackSource.official;
  }

  bool ownsPlaybackChoice(NeteaseTrackSourceChoice choice) =>
      identical(_active, choice);
}

class NeteaseTrackSources extends Notifier<NeteaseTrackSourceChoices> {
  @override
  NeteaseTrackSourceChoices build() {
    ref.watch(
      platformAccountProvider.select((a) => (a.value?.ownerId, a.value?.token)),
    );
    return const NeteaseTrackSourceChoices();
  }

  NeteaseTrackSourceChoice select(String trackId, NeteaseTrackSource source) {
    final choice = NeteaseTrackSourceChoice(trackId, source);
    state = NeteaseTrackSourceChoices({
      ...state._remembered,
      trackId: choice,
    }, choice);
    return choice;
  }

  /// An official member may return to a song through history or on repeat.
  /// Only an explicit choice for the active song follows the audio transport.
  void leaveTrack(String trackId) {
    if (state._active?.trackId == trackId) {
      state = NeteaseTrackSourceChoices(state._remembered);
    }
  }

  void restore(
    NeteaseTrackSourceChoice failed,
    NeteaseTrackSourceChoices previous, {
    required String? playingTrackId,
  }) {
    if (!identical(state._remembered[failed.trackId], failed)) return;
    final remembered = {...state._remembered};
    final oldChoice = previous._remembered[failed.trackId];
    if (oldChoice == null) {
      remembered.remove(failed.trackId);
    } else {
      remembered[failed.trackId] = oldChoice;
    }
    final active = state.ownsPlaybackChoice(failed)
        ? (previous._active?.trackId == playingTrackId
              ? previous._active
              : null)
        : state._active;
    state = NeteaseTrackSourceChoices(remembered, active);
  }
}
