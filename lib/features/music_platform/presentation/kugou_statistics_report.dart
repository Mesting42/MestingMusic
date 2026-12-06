part of 'kugou_listening_profile_pages.dart';

/// Only a successful, explicitly empty official response reaches this branch.
/// Network/auth failures retain their own feedback above it.
class _OfficialEmptyReport extends StatefulWidget {
  const _OfficialEmptyReport({required this.period, required this.reader});
  final KugouListenPeriod period;
  final KugouListeningProfileReader reader;
  @override
  State<_OfficialEmptyReport> createState() => _OfficialEmptyReportState();
}

class _OfficialEmptyReportState extends State<_OfficialEmptyReport> {
  int _offset = 0;
  @override
  Widget build(BuildContext context) {
    final state = widget.reader.recommendations;
    final songs = state.value ?? const [];
    final visible = songs.isEmpty
        ? songs
        : [
            for (var i = 0; i < math.min(3, songs.length); i++)
              songs[(_offset + i) % songs.length],
          ];
    final period = switch (widget.period) {
      KugouListenPeriod.day => '这一天',
      KugouListenPeriod.week => '这一周',
      KugouListenPeriod.month => '这个月',
      KugouListenPeriod.year => '这一年',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 54, 0, 56),
          child: Column(
            children: [
              Image.asset(
                'assets/images/kugou-report-empty.png',
                width: 138,
                height: 138,
                excludeFromSemantics: true,
              ),
              const SizedBox(height: 22),
              Text(
                '$period没有听歌',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
            ],
          ),
        ),
        Row(
          children: [
            const Expanded(
              child: Text(
                '推荐歌曲',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              tooltip: '换一批推荐歌曲',
              onPressed: state.loading
                  ? null
                  : () {
                      if (songs.isEmpty) {
                        unawaited(
                          widget.reader.loadRecommendations(force: true),
                        );
                      } else {
                        setState(() => _offset = (_offset + 3) % songs.length);
                      }
                    },
              icon: const Icon(CupertinoIcons.refresh),
            ),
          ],
        ),
        if (state.loading && songs.isEmpty) const MusicSkeletonRows(count: 3),
        for (final song in visible)
          EditorialTrackRow(track: song, contextTracks: visible),
        if (state.error != null && songs.isEmpty)
          TextButton(
            onPressed: () => widget.reader.loadRecommendations(force: true),
            child: const Text('推荐歌曲暂未加载，点击重试'),
          ),
        if (!state.loading &&
            state.error == null &&
            state.value?.isEmpty == true)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('酷狗暂未提供推荐歌曲', textAlign: TextAlign.center),
          ),
      ],
    );
  }
}

/// Report-only chrome keeps the official flat header and blue/black backdrop
/// independent of the glass profile, grade and music-age pages in this library.
class _OfficialReportFrame extends StatelessWidget {
  const _OfficialReportFrame({
    required this.title,
    required this.loading,
    required this.children,
    this.onRefresh,
    this.headerAction,
  });

  final String title;
  final bool loading;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final Widget? headerAction;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    return BetaMusicChromeCover(
      child: IconButtonTheme(
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            foregroundColor: skin.ink,
            disabledBackgroundColor: Colors.transparent,
            disabledForegroundColor: skin.ink.withValues(alpha: .25),
          ),
        ),
        child: Scaffold(
          backgroundColor: skin.pageColor,
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: isWindowsDesktop ? 1100 : double.infinity,
                ),
                child: Column(
                  children: [
                    ColoredBox(
                      color: skin.isDarkSurface ? Colors.black : Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            BetaGlassBackButton(compact: isWindowsDesktop),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                title,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            ?headerAction,
                            IconButton(
                              tooltip: '刷新',
                              onPressed: onRefresh == null || loading
                                  ? null
                                  : () => unawaited(onRefresh!()),
                              icon: loading
                                  ? const SizedBox.square(
                                      dimension: 20,
                                      child: BetaActivityIndicator(),
                                    )
                                  : const Icon(
                                      CupertinoIcons.refresh,
                                      size: 21,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          if (!skin.isMagazine)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: 320,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: skin.backdrop,
                                ),
                              ),
                            ),
                          CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            slivers: [
                              if (onRefresh != null)
                                CupertinoSliverRefreshControl(
                                  onRefresh: onRefresh,
                                ),
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(
                                  15,
                                  8,
                                  15,
                                  32,
                                ),
                                sliver: SliverList.list(children: children),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The official chooser selects report periods instead of arbitrary days in
/// a calendar. Each choice maps to the same date sent by previous/next.
class _ReportDateChoices extends StatelessWidget {
  const _ReportDateChoices({
    required this.period,
    required this.dates,
    required this.selected,
  });
  final KugouListenPeriod period;
  final List<DateTime> dates;
  final DateTime selected;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            '选择时间范围',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: dates.length,
            itemBuilder: (context, index) {
              final date = dates[index];
              return ListTile(
                selected: date == selected,
                title: Text(_reportRange(period, date)),
                trailing: date == selected
                    ? const Icon(CupertinoIcons.check_mark, size: 18)
                    : null,
                onTap: () => Navigator.pop(context, date),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

/// V2 puts the small segment and range on one row. Magazine retains the
/// full-width segment with a second date row. Large text also uses two rows.
class _OfficialPeriodControl extends StatelessWidget {
  const _OfficialPeriodControl({
    required this.period,
    required this.date,
    required this.onChanged,
    required this.onChooseDate,
    required this.onPrevious,
    required this.onNext,
  });
  final KugouListenPeriod period;
  final DateTime date;
  final ValueChanged<KugouListenPeriod> onChanged;
  final VoidCallback onChooseDate;
  final VoidCallback? onPrevious, onNext;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final showRange = period != KugouListenPeriod.year || skin.isMagazine;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final control = _ReportSegments(period: period, onChanged: onChanged);
    final range = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '上一${period.label}',
          onPressed: onPrevious,
          icon: const Icon(CupertinoIcons.chevron_left, size: 13),
          constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
          padding: const EdgeInsets.all(8),
        ),
        Flexible(
          child: TextButton(
            onPressed: onChooseDate,
            style: TextButton.styleFrom(
              foregroundColor: skin.ink,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
              minimumSize: const Size(0, 44),
              textStyle: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontSize: 13),
            ),
            child: Text(
              _reportRange(period, date),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        IconButton(
          tooltip: '下一${period.label}',
          onPressed: onNext,
          icon: const Icon(CupertinoIcons.chevron_right, size: 13),
          constraints: const BoxConstraints(minWidth: 32, minHeight: 44),
          padding: const EdgeInsets.all(8),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            skin.isMagazine || scale > 1.2 || constraints.maxWidth < 300;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              control,
              if (showRange) Center(child: range),
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: 128, child: control),
            if (showRange) ...[
              const SizedBox(width: 8),
              Expanded(child: range),
            ],
          ],
        );
      },
    );
  }
}

class _ReportSegments extends StatelessWidget {
  const _ReportSegments({required this.period, required this.onChanged});
  final KugouListenPeriod period;
  final ValueChanged<KugouListenPeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final visualHeight = math.max(
      25.0,
      MediaQuery.textScalerOf(context).scale(12) * 1.7,
    );
    final hitHeight = math.max(44.0, visualHeight);
    final top = (hitHeight - visualHeight) / 2;
    return SizedBox(
      height: hitHeight,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: top,
              height: visualHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: skin.dateBackground,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: top,
              height: visualHeight,
              width: constraints.maxWidth / 4,
              child: AnimatedSlide(
                offset: Offset(period.index.toDouble(), 0),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                curve: Curves.ease,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Row(
                children: [
                  for (final value in KugouListenPeriod.values)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: value == period,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: value == period
                                ? Colors.black
                                : skin.ink,
                            padding: EdgeInsets.zero,
                            minimumSize: Size.zero,
                            textStyle: Theme.of(
                              context,
                            ).textTheme.bodyMedium?.copyWith(fontSize: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          onPressed: () {
                            if (value != period) onChanged(value);
                          },
                          child: Text(value.label),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _reportRange(KugouListenPeriod period, DateTime date) {
  String day(DateTime value) =>
      '${value.month.toString().padLeft(2, '0')}.${value.day.toString().padLeft(2, '0')}';
  return switch (period) {
    KugouListenPeriod.day => day(date),
    KugouListenPeriod.week =>
      '${day(date)} - ${day(DateTime(date.year, date.month, date.day + 6))}',
    KugouListenPeriod.month =>
      '${day(DateTime(date.year, date.month))} - ${day(DateTime(date.year, date.month + 1, 0))}',
    KugouListenPeriod.year => '${date.year}年',
  };
}

class _ReportIdentity extends StatelessWidget {
  const _ReportIdentity({required this.session, this.totalSeconds});
  final PlatformSession session;
  final int? totalSeconds;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 8, 2, 16),
    child: Row(
      children: [
        PlatformAvatar(
          url: session.avatarUrl,
          size: 38,
          owner: session.avatarUrl.isEmpty ? null : session.ownerId,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                session.nickname.isEmpty ? '酷狗用户' : session.nickname,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (totalSeconds != null)
                Text(
                  '累计听歌 ${(totalSeconds! / 3600).floor()} 小时',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Only the report's returned song covers enter the collage. Missing images
/// use a static music glyph, avoiding another indefinite loading animation.
class _ReportCoverWall extends StatefulWidget {
  const _ReportCoverWall({
    required this.songs,
    required this.count,
    this.annual = false,
  });
  final List<Map<String, dynamic>> songs;
  final int? count;
  final bool annual;

  @override
  State<_ReportCoverWall> createState() => _ReportCoverWallState();
}

class _ReportCoverWallState extends State<_ReportCoverWall>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );
  ScrollPosition? _scroll;
  bool _motionAllowed = false;
  bool _hasCovers = false;
  bool _motionCheckPending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (_scroll != scroll) {
      _scroll?.isScrollingNotifier.removeListener(_scheduleMotionCheck);
      _scroll = scroll;
      scroll?.isScrollingNotifier.addListener(_scheduleMotionCheck);
    }
    _scheduleMotionCheck();
  }

  // Scroll activity can change during sliver layout. Wait for a settled
  // transform before checking visibility, and stop animation during dragging.
  void _scheduleMotionCheck() {
    if (!_motionAllowed ||
        !_hasCovers ||
        _scroll?.isScrollingNotifier.value == true) {
      _motion.stop();
    }
    if (_motionCheckPending) return;
    _motionCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _motionCheckPending = false;
      if (mounted) _syncMotion();
    });
  }

  void _syncMotion() {
    if (!_motionAllowed ||
        !_hasCovers ||
        _scroll?.isScrollingNotifier.value == true) {
      _motion.stop();
      return;
    }
    final box = context.findRenderObject();
    final visible =
        box is RenderBox &&
        box.attached &&
        box.hasSize &&
        (box.localToGlobal(Offset.zero) & box.size).overlaps(
          Offset.zero & MediaQuery.sizeOf(context),
        );
    if (visible) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.stop();
    }
  }

  @override
  void didUpdateWidget(covariant _ReportCoverWall oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMotionCheck();
  }

  @override
  void dispose() {
    _scroll?.isScrollingNotifier.removeListener(_scheduleMotionCheck);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final covers = widget.songs
        .take(3)
        .map((row) {
          final song = widget.annual ? row : kugouObject(row['song_info']);
          for (final key
              in widget.annual ? const ['cover', 'pic'] : const ['cover']) {
            final uri = PlatformSession.picture(song[key]);
            if (uri.isNotEmpty) return uri;
          }
          return '';
        })
        .toList(growable: false);
    _hasCovers = covers.any((uri) => uri.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasCovers) _wall(covers),
        if (widget.count != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${widget.count}',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const TextSpan(text: ' 首', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _wall(List<String> covers) => ClipRRect(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
    child: Row(
      children: [
        for (var index = 0; index < covers.length; index++)
          Expanded(
            child: AspectRatio(
              aspectRatio: .95,
              child: AnimatedBuilder(
                animation: _motion,
                child: covers[index].isEmpty
                    ? ColoredBox(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        child: const Icon(CupertinoIcons.music_note),
                      )
                    : ArtworkImage(
                        uri: covers[index],
                        decodeWidth: 240,
                        frameOwner:
                            'report-cover:${widget.songs[index]['mixsongid'] ?? widget.songs[index]['id']}:$index:${covers[index]}',
                      ),
                builder: (context, child) {
                  final phase = _motion.value * math.pi * 2;
                  return Transform.translate(
                    offset: Offset(0, math.sin(phase + index * 1.8) * 2.5),
                    child: Transform.rotate(
                      angle: math.sin(phase + index) * .008,
                      child: child,
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    ),
  );
}

/// V2 shows the summary, song and singer modules only when they have
/// official data. A missing module must not appear with a synthesized count.
class _PeriodReportSections extends StatelessWidget {
  const _PeriodReportSections({required this.statistics, required this.latest});
  final KugouListeningStatistics statistics;
  final bool latest;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final weekly = statistics.period == KugouListenPeriod.week;
    final songRows = statistics.rows('rank_song');
    final singerRows = statistics.rows('rank_singer');
    final loopRows = statistics.rows('rank_song_loop');
    final memory = kugouObject(statistics.raw['last_year_today']);
    final memorySongs = memory['song_infos'];
    final count = statistics.songCount;
    final streak = kugouNonnegative(statistics.raw['continue_listen_days']);
    final favorites = kugouNonnegative(statistics.raw['song_new_favorite']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ReportHero(statistics: statistics, songs: songRows),
        if (!weekly && !skin.isMagazine && songRows.isNotEmpty)
          Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              // Large windows should reveal the summary below the artwork.
              constraints: BoxConstraints(
                maxWidth: isWindowsDesktop ? 720 : double.infinity,
              ),
              child: _ReportCoverWall(
                songs: songRows,
                count: count,
                annual: statistics.annual,
              ),
            ),
          ),
        _ReportSummary(statistics: statistics, latest: latest),
        if (!statistics.annual &&
            (count != null || (streak ?? 0) > 0 || (favorites ?? 0) > 0)) ...[
          const SizedBox(height: 12),
          _ReportSurface(
            child: Wrap(
              spacing: 24,
              runSpacing: 10,
              children: [
                if (count != null) _ReportMetric('听歌总数', '$count 首'),
                if ((streak ?? 0) > 0) _ReportMetric('连续听歌', '$streak 天'),
                if ((favorites ?? 0) > 0) _ReportMetric('新增收藏', '$favorites 首'),
              ],
            ),
          ),
        ],
        if (!statistics.annual) ...[
          const SizedBox(height: 12),
          _ReportFavoriteModules(statistics: statistics),
        ],
        if (songRows.isNotEmpty)
          if (weekly)
            _WeeklySongRank(songs: songRows)
          else
            _ReportSongRank(title: '歌曲收听榜', songs: songRows),
        if (loopRows.isNotEmpty && !statistics.annual)
          _ReportSongRank(title: '单曲循环榜', songs: loopRows),
        if (weekly && singerRows.isNotEmpty)
          _WeeklySingerRank(singers: singerRows),
        if (!weekly && singerRows.isNotEmpty) ...[
          const _SectionTitle('歌手收听榜'),
          _ReportSurface(
            child: Column(
              children: [for (final row in singerRows) _RankSinger(row: row)],
            ),
          ),
        ],
        if (weekly)
          _WeeklyMemories(statistics: statistics)
        else if (!statistics.annual &&
            memorySongs is List &&
            memorySongs.isNotEmpty)
          _ReportSpecialMemory(statistics: statistics),
      ],
    );
  }
}

/// The official V2 page places the two personal highlights before the full
/// rankings. The cards are data-driven and disappear independently when one
/// module is absent from the response.
class _ReportFavoriteModules extends StatelessWidget {
  const _ReportFavoriteModules({required this.statistics});
  final KugouListeningStatistics statistics;

  @override
  Widget build(BuildContext context) {
    final song = statistics.favoriteSong;
    final singer = statistics.favoriteSinger;
    if (song.isEmpty && singer.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (song.isNotEmpty)
          Expanded(
            child: _ReportHighlightCard(
              title: '最爱歌曲',
              name: '最爱 · ${song['name'] ?? '歌曲'}',
              subtitle: '${song['singer_name'] ?? ''}',
              image: PlatformSession.picture(song['cover']),
              icon: CupertinoIcons.music_note_2,
            ),
          ),
        if (song.isNotEmpty && singer.isNotEmpty) const SizedBox(width: 10),
        if (singer.isNotEmpty)
          Expanded(
            child: _ReportHighlightCard(
              title: '最爱歌手',
              name: '最爱 · ${singer['name'] ?? singer['singer_name'] ?? '歌手'}',
              subtitle: '你的热爱让TA闪闪发光',
              image: PlatformSession.picture(
                singer['avatar'] ?? singer['singer_pic'],
              ),
              icon: CupertinoIcons.person_fill,
              avatar: true,
            ),
          ),
      ],
    );
  }
}

class _ReportHighlightCard extends StatelessWidget {
  const _ReportHighlightCard({
    required this.title,
    required this.name,
    required this.subtitle,
    required this.image,
    required this.icon,
    this.avatar = false,
  });
  final String title, name, subtitle, image;
  final IconData icon;
  final bool avatar;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final artwork = image.isEmpty
        ? DecoratedBox(
            decoration: BoxDecoration(color: skin.moduleColor),
            child: Icon(icon, color: skin.mutedInk, size: 28),
          )
        : ArtworkImage(
            uri: image,
            width: 68,
            height: 68,
            decodeWidth: 180,
            frameOwner: 'report-highlight:$title:$image',
          );
    return _ReportSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12, color: skin.mutedInk)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(avatar ? 34 : 8),
            child: SizedBox(width: 68, height: 68, child: artwork),
          ),
          const SizedBox(height: 8),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: skin.mutedInk),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReportSpecialMemory extends StatelessWidget {
  const _ReportSpecialMemory({required this.statistics});
  final KugouListeningStatistics statistics;

  @override
  Widget build(BuildContext context) {
    final memories =
        <({String title, String subtitle, List<Map<String, dynamic>> songs})>[
          if (statistics.lastYearTodaySongs.isNotEmpty)
            (
              title: statistics.period == KugouListenPeriod.month
                  ? '去年本月'
                  : '去年今日',
              subtitle: '特别记忆',
              songs: statistics.lastYearTodaySongs,
            ),
          if (statistics.longestDate['song_infos'] is List &&
              (statistics.longestDate['song_infos'] as List).isNotEmpty)
            (
              title: '最长听歌日',
              subtitle: '特别记忆',
              songs: (statistics.longestDate['song_infos'] as List)
                  .whereType<Map>()
                  .map(kugouObject)
                  .toList(growable: false),
            ),
        ];
    if (memories.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionTitle('特别记忆'),
        for (final memory in memories)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ReportSurface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    memory.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 88,
                    child: Row(
                      children: [
                        for (final row in memory.songs.take(3))
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child:
                                    PlatformSession.picture(
                                      row['cover'],
                                    ).isEmpty
                                    ? ColoredBox(
                                        color: KugouStatisticsAppearance.of(
                                          context,
                                        ).moduleColor,
                                        child: const Icon(
                                          CupertinoIcons.music_note,
                                        ),
                                      )
                                    : ArtworkImage(
                                        uri: PlatformSession.picture(
                                          row['cover'],
                                        ),
                                        width: double.infinity,
                                        height: 88,
                                        decodeWidth: 180,
                                        frameOwner:
                                            'report-memory:${row['mixsongid'] ?? row['id']}',
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    memory.subtitle,
                    style: TextStyle(
                      fontSize: 11,
                      color: KugouStatisticsAppearance.of(context).mutedInk,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The official day/week/month pages lead with a dense summary block before
/// the detailed cards. It intentionally uses only fields returned by the
/// current report contract, so missing account data stays visibly missing.
class _ReportHero extends StatelessWidget {
  const _ReportHero({required this.statistics, required this.songs});
  final KugouListeningStatistics statistics;
  final List<Map<String, dynamic>> songs;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final seconds = statistics.seconds;
    final count = statistics.songCount;
    final days = statistics.days;
    final label = switch (statistics.period) {
      KugouListenPeriod.day => '今日听歌',
      KugouListenPeriod.week => '本周听歌',
      KugouListenPeriod.month => '本月听歌',
      KugouListenPeriod.year => '年度听歌',
    };
    final accent = skin.isDarkSurface
        ? const Color(0xff1d5e8e)
        : const Color(0xffdfeefa);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent, skin.summaryColor],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: skin.ink,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            seconds == null ? '官方暂未返回时长' : '$label ${kugouDuration(seconds)}',
            style: TextStyle(
              color: skin.ink,
              fontSize: 30,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              if (count != null) _HeroMetric('听过', '$count 首歌曲', skin.ink),
              if (days != null) _HeroMetric('陪伴', '$days 天', skin.ink),
            ],
          ),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: 14),
            SizedBox(
              height: 54,
              child: Row(
                children: [
                  for (final (index, row) in songs.take(5).indexed)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: index == 4 ? 0 : 5),
                        child: _HeroCover(row: row, index: index),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric(this.label, this.value, this.color);
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(color: color.withValues(alpha: .72), fontSize: 11),
      ),
      const SizedBox(height: 2),
      Text(value, style: TextStyle(color: color, fontSize: 13)),
    ],
  );
}

class _HeroCover extends StatelessWidget {
  const _HeroCover({required this.row, required this.index});
  final Map<String, dynamic> row;
  final int index;

  @override
  Widget build(BuildContext context) {
    final song = kugouObject(row['song_info']);
    final uri = PlatformSession.picture(song['cover'] ?? song['pic']);
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: uri.isEmpty
          ? ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Center(child: Text('${index + 1}')),
            )
          : ArtworkImage(
              uri: uri,
              width: double.infinity,
              height: 54,
              decodeWidth: 160,
              frameOwner: 'report-hero-cover:$index:$uri',
            ),
    );
  }
}

class _ReportMetric extends StatelessWidget {
  const _ReportMetric(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 13, color: skin.mutedInk)),
        const SizedBox(height: 5),
        Text(
          value,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w600,
            color: skin.ink,
          ),
        ),
      ],
    );
  }
}

class _ReportSongRank extends StatelessWidget {
  const _ReportSongRank({required this.title, required this.songs});
  final String title;
  final List<Map<String, dynamic>> songs;

  @override
  Widget build(BuildContext context) {
    // The preview is bounded. The full rank is a lazy list so opening the
    // report and rapidly scrolling never lays out every returned artwork row.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(title),
        _ReportSurface(
          child: Column(
            children: [
              for (final (index, row) in songs.indexed.take(3))
                _RankSong(row: row, rank: index + 1),
              if (songs.length > 3)
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    betaContentRoute<void>(
                      _ReportRankPage(
                        title: title,
                        songs: songs,
                        skin: KugouStatisticsAppearance.of(context),
                      ),
                    ),
                  ),
                  child: const Text('查看完整榜单'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReportRankPage extends StatelessWidget {
  const _ReportRankPage({
    required this.title,
    required this.songs,
    required this.skin,
  });
  final String title;
  final List<Map<String, dynamic>> songs;
  final KugouStatisticsSkin skin;

  @override
  Widget build(BuildContext context) => KugouStatisticsAppearance(
    skin: skin,
    child: Theme(
      data: skin.theme(Theme.of(context)),
      child: BetaMusicChromeCover(
        child: Scaffold(
          appBar: AppBar(title: Text(title)),
          body: ListView.builder(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            itemCount: songs.length,
            itemBuilder: (context, index) =>
                _RankSong(row: songs[index], rank: index + 1),
          ),
        ),
      ),
    ),
  );
}

class _ReportSummary extends StatelessWidget {
  const _ReportSummary({required this.statistics, required this.latest});
  final KugouListeningStatistics statistics;
  final bool latest;

  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    final period = statistics.period;
    final month = period == KugouListenPeriod.month;
    final previous = kugouNonnegative(statistics.raw['last_listen_duration']);
    final seconds = statistics.seconds;
    final percent = num.tryParse(
      '${statistics.raw['duration_defeat_percent']}',
    );
    final activeLabel = statistics.activePeriodLabel;
    final comparison =
        period != KugouListenPeriod.year && seconds != null && previous != null
        ? seconds == previous
              ? '与${period == KugouListenPeriod.day ? '昨' : '上'}${period.label}持平'
              : '比${period == KugouListenPeriod.day ? '昨' : '上'}${period.label}${seconds > previous ? '多' : '少'}${kugouDuration((seconds - previous).abs())}'
        : percent != null && percent > 0
        ? '超过${(percent / 100).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%的人'
        : null;
    final label = period == KugouListenPeriod.year
        ? '${statistics.date.year}年听歌'
        : latest
        ? (period == KugouListenPeriod.day ? '今日听歌' : '本${period.label}听歌')
        : '${_reportRange(period, statistics.date)} 听歌';
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            if (period != KugouListenPeriod.day && statistics.days != null)
              Text(
                '${statistics.days}天共',
                style: const TextStyle(fontSize: 12),
              ),
            Text(
              seconds == null ? '官方暂未返回时长' : kugouDuration(seconds),
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w600,
                color: skin.isMagazine ? Colors.white : skin.accent,
              ),
            ),
          ],
        ),
        if (activeLabel != null || comparison != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (activeLabel != null) Text('活跃时段 $activeLabel'),
                if (comparison != null) Text(comparison),
              ],
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (skin.isMagazine) const _SectionTitle('听歌小结'),
        _ReportSurface(
          color: skin.summaryColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              if (seconds == 0)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('这段时间官方暂未记录有效收听。'),
                ),
              if (!month && statistics.series.isNotEmpty) ...[
                const SizedBox(height: 8),
                _ReportTimeline(statistics: statistics),
              ],
              if (month && statistics.calendarDays.isNotEmpty) ...[
                const SizedBox(height: 16),
                _ReportCalendar(statistics: statistics),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ReportSurface extends StatelessWidget {
  const _ReportSurface({required this.child, this.color});
  final Widget child;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color ?? KugouStatisticsAppearance.of(context).moduleColor,
      borderRadius: BorderRadius.circular(4),
    ),
    child: child,
  );
}

class _ReportLoading extends StatelessWidget {
  const _ReportLoading();
  @override
  Widget build(BuildContext context) => const _ReportSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MusicSkeletonBlock(width: 120, height: 16, animated: false),
        SizedBox(height: 16),
        MusicSkeletonBlock(width: 180, height: 30, animated: false),
        SizedBox(height: 16),
        MusicSkeletonBlock(height: 120, animated: false),
      ],
    ),
  );
}

/// The monthly calendar reads every_days independently of the six-month trend.
/// An unreturned day remains blank; a real zero remains available in its tip.
class _ReportCalendar extends StatelessWidget {
  const _ReportCalendar({required this.statistics});
  final KugouListeningStatistics statistics;

  @override
  Widget build(BuildContext context) {
    final month = statistics.date;
    final first = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final byDate = {
      for (final row in statistics.calendarDays) '${row['date']}': row,
    };
    final prefix = '${month.year}${month.month.toString().padLeft(2, '0')}';
    final skin = KugouStatisticsAppearance.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '本月收听日历',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final label in const ['一', '二', '三', '四', '五', '六', '日'])
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth / 7;
            final height = math.max(width, 24 * scale);
            return Wrap(
              children: [
                for (var index = 0; index < first.weekday - 1; index++)
                  SizedBox(width: width, height: height),
                for (var day = 1; day <= last.day; day++)
                  Builder(
                    builder: (context) {
                      final row =
                          byDate['$prefix${day.toString().padLeft(2, '0')}'];
                      final seconds = kugouNonnegative(
                        row?['duration'] ?? row?['listen_duration'],
                      );
                      final song = kugouObject(
                        row?['song_info'] ?? row?['song'],
                      );
                      final cover = PlatformSession.picture(song['cover']);
                      final hasSong =
                          '${song['name'] ?? ''}'.isNotEmpty &&
                          (seconds ?? 0) > 0;
                      final tip =
                          '${month.month}月$day日 · ${seconds == null ? '官方暂未返回记录' : kugouDuration(seconds)}${hasSong ? '\n${song['name']}' : ''}';
                      return SizedBox(
                        width: width,
                        height: height,
                        child: Tooltip(
                          triggerMode: TooltipTriggerMode.tap,
                          message: tip,
                          child: Semantics(
                            label: tip,
                            button: true,
                            child: Container(
                              margin: const EdgeInsets.all(2),
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: skin.isDarkSurface
                                    ? const Color(0xFF505050)
                                    : const Color(0xFFF4F4F4),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hasSong && cover.isNotEmpty)
                                    ArtworkImage(
                                      uri: cover,
                                      decodeWidth: 100,
                                      frameOwner:
                                          'report-day:${statistics.date}:$day:${song['mixsongid']}',
                                    ),
                                  Align(
                                    alignment: Alignment.bottomRight,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 3,
                                        vertical: 1,
                                      ),
                                      // White date text stays readable even
                                      // over a fully white album cover.
                                      color: hasSong && cover.isNotEmpty
                                          ? const Color(0x99000000)
                                          : Colors.transparent,
                                      child: Text(
                                        '$day',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: hasSong && cover.isNotEmpty
                                              ? Colors.white
                                              : skin.ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
