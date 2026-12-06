part of 'kugou_listening_profile_pages.dart';

class _WeeklySongRank extends StatelessWidget {
  const _WeeklySongRank({required this.songs});
  final List<Map<String, dynamic>> songs;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    const title = '本周歌曲收听榜';
    final lead = kugouObject(songs.first['song_info']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WeeklySectionHeading(
          title,
          onMore: songs.length > 5
              ? () => Navigator.of(context).push(
                  betaContentRoute<void>(
                    _ReportRankPage(title: title, songs: songs, skin: skin),
                  ),
                )
              : null,
        ),
        _WeeklyPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _WeeklyPlayableArtwork(
                song: lead,
                width: double.infinity,
                height: 154,
              ),
              if (songs.length > 1) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 62,
                  child: Row(
                    children: [
                      for (final row in songs.skip(1).take(4))
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: _WeeklyPlayableArtwork(
                              song: kugouObject(row['song_info']),
                              width: double.infinity,
                              height: 62,
                              showPlayIcon: false,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              for (final (index, row) in songs.indexed.take(5))
                _WeeklySongRow(rank: index + 1, row: row),
            ],
          ),
        ),
      ],
    );
  }
}

class _WeeklySongRow extends StatelessWidget {
  const _WeeklySongRow({required this.rank, required this.row});
  final int rank;
  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final song = kugouObject(row['song_info']);
    final count = kugouNonnegative(row['count']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 22, child: _WeeklyRankNumber(rank)),
          const SizedBox(width: 6),
          _WeeklyPlayableArtwork(
            song: song,
            width: 42,
            height: 42,
            showPlayIcon: false,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${song['name'] ?? '歌曲名称暂未返回'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (song['singer_name'] case final String artist
                    when artist.isNotEmpty)
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: skin.mutedInk),
                  ),
              ],
            ),
          ),
          if (count != null) _WeeklyCount(count),
        ],
      ),
    );
  }
}

class _WeeklySingerRank extends StatelessWidget {
  const _WeeklySingerRank({required this.singers});
  final List<Map<String, dynamic>> singers;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    const title = '本周歌手收听榜';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WeeklySectionHeading(
          title,
          onMore: singers.length > 7
              ? () => Navigator.of(context).push(
                  betaContentRoute<void>(
                    KugouStatisticsAppearance(
                      skin: skin,
                      child: Theme(
                        data: skin.theme(Theme.of(context)),
                        child: BetaMusicChromeCover(
                          child: Scaffold(
                            appBar: AppBar(title: const Text(title)),
                            body: ListView.builder(
                              padding: const EdgeInsets.all(16),
                              itemCount: singers.length,
                              itemBuilder: (_, index) => _WeeklySingerRow(
                                rank: index + 1,
                                row: singers[index],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : null,
        ),
        _WeeklyPanel(
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (index, row) in singers.indexed.take(3))
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: _WeeklySingerRow(
                          rank: index + 1,
                          row: row,
                          featured: true,
                        ),
                      ),
                    ),
                ],
              ),
              if (singers.length > 3) const Divider(height: 18),
              for (final (index, row) in singers.indexed.skip(3).take(4))
                _WeeklySingerRow(rank: index + 1, row: row),
            ],
          ),
        ),
      ],
    );
  }
}

class _WeeklySingerRow extends StatelessWidget {
  const _WeeklySingerRow({
    required this.rank,
    required this.row,
    this.featured = false,
  });
  final int rank;
  final Map<String, dynamic> row;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final singer = kugouObject(row['singer_info']);
    final count = kugouNonnegative(row['total']);
    final singerId = kugouNonnegative(
      singer['id'] ?? singer['singer_id'] ?? singer['author_id'],
    );
    final avatar = PlatformAvatar(
      url: PlatformSession.picture(singer['avatar'] ?? singer['singer_pic']),
      size: featured && rank == 1
          ? 62
          : featured
          ? 49
          : 41,
    );
    final name = Text(
      '${singer['name'] ?? singer['singer_name'] ?? '歌手名称暂未返回'}',
      textAlign: featured ? TextAlign.center : TextAlign.start,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontWeight: FontWeight.w600),
    );
    final follow = singerId != null && singerId > 0
        ? KugouSingerFollowButton(
            '$singerId',
            key: ValueKey('weekly-singer-$singerId'),
          )
        : null;
    if (featured) {
      return Column(
        children: [
          SizedBox(height: 64, child: Center(child: avatar)),
          const SizedBox(height: 5),
          _WeeklyRankNumber(rank),
          name,
          if (count != null) _WeeklyCount(count),
          ?follow,
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 22, child: _WeeklyRankNumber(rank)),
          const SizedBox(width: 6),
          avatar,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [name, ?follow],
            ),
          ),
          if (count != null) _WeeklyCount(count),
        ],
      ),
    );
  }
}

class _WeeklyMemories extends StatelessWidget {
  const _WeeklyMemories({required this.statistics});
  final KugouListeningStatistics statistics;

  @override
  Widget build(BuildContext context) {
    final longest = statistics.longestDate;
    final latest = statistics.latestDate;
    final recalled = statistics.rows('song_memory_infos').firstOrNull;
    final remembered = kugouObject(recalled?['song_info']);
    final listens = kugouObject(recalled?['accumulate_play']);
    final first = kugouObject(recalled?['first_listen']);
    final count = kugouNonnegative(listens['total']);
    final time = kugouNonnegative(listens['duration']);
    final longSongs = longest['song_infos'] is List
        ? (longest['song_infos'] as List)
              .whereType<Map>()
              .map(kugouObject)
              .take(3)
              .toList()
        : <Map<String, dynamic>>[];
    final longDuration = kugouNonnegative(longest['duration']);
    final lateSong = kugouObject(latest['song_info']);
    final lateEpoch = kugouNonnegative(latest['ts']);
    final lateDate =
        lateEpoch == null || lateEpoch == 0 || lateEpoch > 4102444800000
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            lateEpoch < 100000000000 ? lateEpoch * 1000 : lateEpoch,
          );
    final localizations = MaterialLocalizations.of(context);
    final cards = <Widget>[
      if (remembered.isNotEmpty)
        _WeeklyMemoryCard(
          icon: CupertinoIcons.music_note_2,
          title: '歌曲回忆',
          heading: '${remembered['name'] ?? ''}',
          detail: [
            if (_weeklyDate(context, first['date'] ?? first['ts'])
                case final String date)
              '首次收听 · $date',
            if (count != null) '累计 $count 次',
            if (time != null) kugouDuration(time),
          ].join(' · '),
          songs: [remembered],
        ),
      if (longSongs.isNotEmpty)
        _WeeklyMemoryCard(
          icon: CupertinoIcons.clock,
          title: '听歌最久',
          heading: _weeklyDate(context, longest['date']) ?? '',
          detail: longDuration == null
              ? ''
              : '听了 ${kugouDuration(longDuration)}',
          songs: longSongs,
        ),
      if (lateSong.isNotEmpty)
        _WeeklyMemoryCard(
          icon: CupertinoIcons.moon_stars,
          title: '最晚听歌',
          heading: lateDate == null
              ? ''
              : localizations.formatShortMonthDay(lateDate),
          detail: [
            if (lateDate != null)
              localizations.formatTimeOfDay(
                TimeOfDay.fromDateTime(lateDate),
                alwaysUse24HourFormat: true,
              ),
            if (lateSong['name'] case final String name) '在听《$name》',
          ].join(' '),
          songs: [lateSong],
        ),
      if (statistics.lastYearTodaySongs.isNotEmpty)
        _WeeklyMemoryCard(
          icon: CupertinoIcons.calendar,
          title: '去年今日',
          heading: _weeklyDate(context, statistics.lastYearToday['date']) ?? '',
          detail: '',
          songs: statistics.lastYearTodaySongs.take(3).toList(),
        ),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _WeeklySectionHeading('特别记忆'),
        for (final card in cards)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: card),
      ],
    );
  }
}

String? _weeklyDate(BuildContext context, Object? value) {
  final raw = '${value ?? ''}';
  DateTime? date;
  if (RegExp(r'^\d{8}$').hasMatch(raw)) {
    date = DateTime.tryParse(raw);
  } else if (RegExp(r'^\d{10}(\d{3})?$').hasMatch(raw)) {
    final epoch = int.parse(raw);
    if (epoch <= 4102444800000) {
      date = DateTime.fromMillisecondsSinceEpoch(
        raw.length == 10 ? epoch * 1000 : epoch,
      );
    }
  } else {
    date = DateTime.tryParse(raw);
  }
  return date == null
      ? null
      : MaterialLocalizations.of(context).formatShortMonthDay(date);
}

class _WeeklyMemoryCard extends StatelessWidget {
  const _WeeklyMemoryCard({
    required this.icon,
    required this.title,
    required this.heading,
    required this.detail,
    required this.songs,
  });
  final IconData icon;
  final String title, heading, detail;
  final List<Map<String, dynamic>> songs;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    return _WeeklyPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: skin.accent, size: 17),
              const SizedBox(width: 7),
              Expanded(
                child: Text(title, style: TextStyle(color: skin.accent)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final (index, song) in songs.indexed)
                Expanded(
                  flex: index == 0 ? 2 : 1,
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: index == songs.length - 1 ? 0 : 6,
                    ),
                    child: _WeeklyPlayableArtwork(
                      song: song,
                      width: double.infinity,
                      height: songs.length == 1 ? 168 : 112,
                    ),
                  ),
                ),
            ],
          ),
          if (heading.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              heading,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
          ],
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(detail, style: TextStyle(color: skin.mutedInk)),
          ],
        ],
      ),
    );
  }
}

class _WeeklyPlayableArtwork extends ConsumerStatefulWidget {
  const _WeeklyPlayableArtwork({
    required this.song,
    required this.width,
    required this.height,
    this.showPlayIcon = true,
  });
  final Map<String, dynamic> song;
  final double width, height;
  final bool showPlayIcon;

  @override
  ConsumerState<_WeeklyPlayableArtwork> createState() =>
      _WeeklyPlayableArtworkState();
}

class _WeeklyPlayableArtworkState
    extends ConsumerState<_WeeklyPlayableArtwork> {
  bool _busy = false;

  Future<void> _play(String id, String cover) async {
    final owner = ref.read(platformAccountProvider).value;
    if (owner?.platform != MusicPlatform.kugou || _busy) return;
    final song = widget.song;
    setState(() => _busy = true);
    try {
      final track = await ref
          .read(kugouHistoryRecordingProvider)
          .resolve(
            OfficialHistoryFact(
              id,
              null,
              null,
              title: '${song['name'] ?? ''}',
              artist: '${song['singer_name'] ?? ''}',
              cover: cover,
              hash: '${song['hash'] ?? ''}',
            ),
          );
      if (!mounted ||
          !identical(ref.read(platformAccountProvider).value, owner)) {
        return;
      }
      await playBetaSelection(context, ref, track);
    } on Object catch (error) {
      if (mounted &&
          identical(ref.read(platformAccountProvider).value, owner)) {
        showPlatformFailure(context, error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = PlatformSession.picture(widget.song['cover']);
    final id = PlatformSongIdentity.albumRecording(widget.song);
    final skin = KugouStatisticsAppearance.of(context);
    final canPlay = id.isNotEmpty;
    return SizedBox(
      height: widget.height,
      width: widget.width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.height < 70 ? 8 : 16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Color.alphaBlend(
                skin.accent.withValues(alpha: .12),
                skin.moduleColor,
              ),
              child: cover.isEmpty
                  ? Icon(CupertinoIcons.music_note, color: skin.mutedInk)
                  : ArtworkImage(
                      uri: cover,
                      decodeWidth: widget.height < 70 ? 120 : 540,
                      fit: BoxFit.cover,
                    ),
            ),
            if (canPlay)
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _busy ? null : () => _play(id, cover),
                  child: Semantics(
                    button: true,
                    label: '播放${widget.song['name'] ?? '歌曲'}',
                    child: Center(
                      child: _busy
                          ? const CupertinoActivityIndicator(
                              color: Colors.white,
                            )
                          : widget.showPlayIcon
                          ? const CircleAvatar(
                              backgroundColor: Color(0x8C141922),
                              foregroundColor: Colors.white,
                              child: Icon(CupertinoIcons.play_fill, size: 19),
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WeeklySectionHeading extends StatelessWidget {
  const _WeeklySectionHeading(this.title, {this.onMore});
  final String title;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        if (onMore != null)
          TextButton(onPressed: onMore, child: const Text('完整榜单')),
      ],
    ),
  );
}

class _WeeklyPanel extends StatelessWidget {
  const _WeeklyPanel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: skin.moduleColor,
        border: Border.all(color: skin.accent.withValues(alpha: .15)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    );
  }
}

class _WeeklyRankNumber extends StatelessWidget {
  const _WeeklyRankNumber(this.rank);
  final int rank;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    return Text(
      '$rank',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: rank <= 3 ? skin.accent : skin.mutedInk,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _WeeklyCount extends StatelessWidget {
  const _WeeklyCount(this.count);
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Text(
      '播放 $count 次',
      style: TextStyle(
        fontSize: 12,
        color: KugouStatisticsAppearance.of(context).mutedInk,
      ),
    ),
  );
}
