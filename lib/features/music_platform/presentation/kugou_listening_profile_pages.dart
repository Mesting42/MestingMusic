import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../data/kugou_listening_profile_repository.dart';
import '../data/platform_song_identity.dart';
import '../listening_sync/listening_sync_models.dart';
import '../music_platform_providers.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../queue/kugou_song_history.dart';
import 'kugou_song_artist_follow.dart';
import 'platform_feedback.dart';
import '../domain/kugou_listening_profile.dart';
import '../domain/platform_session.dart';
import '../kugou_listening_profile_providers.dart';
import 'kugou_medals_page.dart';
import 'listening_level_card.dart';
import 'platform_avatar.dart';
import 'kugou_statistics_skin.dart';
import 'kugou_standard_authorization_page.dart';
import '../../themes/music_typography.dart';

part 'kugou_statistics_report.dart';
part 'kugou_statistics_chart.dart';
part 'kugou_weekly_sections.dart';

typedef KugouOfficialPageOpener = Future<void> Function(Uri uri);

final _gradePage = Uri.parse(
  'https://m.kugou.com/ssr/listen-level/home?ssr_header_param=266431&isHideTitleBar=1&outerFramework=1',
);
final _gradeRules = Uri.parse(
  'https://activity.kugou.com/voo/v-bf6de1d1/index.html',
);
final _rankRules = Uri.parse(
  'https://activity.kugou.com/voo/v-973b9798/index.html',
);
Uri _reportPage(
  KugouListenPeriod period,
  DateTime date,
) => Uri.https('m.kugou.com', '/ssr/listen-report/home', {
  'isHideTitleBar': '1',
  'dimension': '${period.index}',
  'ssr_header_param': '48',
  'ssr_url_param': '266391',
  'date':
      '${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}',
});

/// 独立资料订阅边界：官方读取不重建个人页下面的完整音乐库。
class KugouPersonalStatistics extends ConsumerStatefulWidget {
  const KugouPersonalStatistics({
    required this.session,
    this.onOpenOfficial,
    this.grouped = false,
    super.key,
  });
  final PlatformSession session;
  final KugouOfficialPageOpener? onOpenOfficial;
  final bool grouped;
  @override
  ConsumerState<KugouPersonalStatistics> createState() =>
      _KugouPersonalStatisticsState();
}

class _KugouPersonalStatisticsState
    extends ConsumerState<KugouPersonalStatistics> {
  KugouListeningProfileReader? _bound;

  @override
  Widget build(BuildContext context) {
    final candidate = ref.watch(kugouListeningProfileReaderProvider);
    final reader = candidate?.belongsTo(widget.session) == true
        ? candidate
        : null;
    if (reader != _bound) {
      _bound = reader;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(reader, _bound)) {
          unawaited(reader?.loadOverview());
        }
      });
    }
    void open(Widget page) =>
        Navigator.of(context).push(betaContentRoute<void>(page));
    Widget contents() {
      final now = ref.read(kugouListeningProfileClockProvider)();
      final total = reader?.statistics(KugouListenPeriod.month, now);
      final age = reader?.grade.value?.musicAge;
      final grade = reader?.grade.value?.level;
      final medal = reader?.medals.value?.total;
      final seconds =
          total?.value?.totalSeconds ?? reader?.grade.value?.seconds;
      final entries =
          <({String id, String value, String label, String hint, Widget page})>[
            (
              id: 'statistics',
              value: seconds == null ? '—' : '${seconds ~/ 3600}小时',
              label: '听歌统计',
              hint: total?.error ?? '查看官方日、周、月、年听歌报告',
              page: KugouListeningStatisticsPage(
                session: widget.session,
                onOpenOfficial: widget.onOpenOfficial,
              ),
            ),
            (
              id: 'age',
              value: age ?? '—',
              label: '乐龄',
              hint: reader?.grade.error ?? '查看酷狗注册乐龄',
              page: KugouMusicAgePage(session: widget.session),
            ),
            (
              id: 'grade',
              value: grade == null ? 'Lv.—' : 'Lv.$grade',
              label: '听歌等级',
              hint: reader?.grade.error ?? '查看官方听歌等级与进度',
              page: KugouListeningGradePage(
                session: widget.session,
                onOpenOfficial: widget.onOpenOfficial,
              ),
            ),
            (
              id: 'medals',
              value: medal == null ? '—' : '$medal枚',
              label: '徽章',
              hint: reader?.medals.error ?? '查看官方勋章收藏馆',
              page: KugouMedalGalleryPage(session: widget.session),
            ),
          ];
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.grouped ? 8 : 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final large = MediaQuery.textScalerOf(context).scale(14) > 21;
            final columns = large ? 2 : 4;
            return Wrap(
              children: [
                for (final (index, entry) in entries.indexed)
                  Container(
                    width: constraints.maxWidth / columns,
                    foregroundDecoration:
                        widget.grouped && index % columns != columns - 1
                        ? BoxDecoration(
                            border: BorderDirectional(
                              end: BorderSide(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant
                                    .withValues(alpha: .42),
                              ),
                            ),
                          )
                        : null,
                    child: Tooltip(
                      message: entry.hint,
                      child: CupertinoButton(
                        key: ValueKey('kugou-personal-${entry.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 12,
                        ),
                        onPressed: () => open(entry.page),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              entry.value,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: MusicTypography.bodySize,
                                fontWeight: MusicTypography.titleWeight,
                                color: Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              entry.label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: MusicTypography.captionSize,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    }

    return reader == null
        ? contents()
        : ListenableBuilder(listenable: reader, builder: (_, _) => contents());
  }
}

/// 三个详情页公用同一个账号周期的Reader。旧账号页面只显示已切换提示。
abstract class _KugouProfileState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T> {
  KugouListeningProfileReader? _bound;
  PlatformSession get session;
  void load(KugouListeningProfileReader reader);
  Future<void> reauthorizeOfficial(KugouListeningProfileReader reader) async {
    final accepted = await openKugouStandardAuthorization(context, session);
    if (accepted && mounted && identical(reader, _bound)) {
      load(reader);
    }
  }

  KugouListeningProfileReader? bind() {
    final candidate = ref.watch(kugouListeningProfileReaderProvider);
    final reader = candidate?.belongsTo(session) == true ? candidate : null;
    if (!identical(reader, _bound)) {
      _bound = reader;
      if (reader != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(reader, _bound)) {
            load(reader);
          }
        });
      }
    }
    return reader;
  }
}

class KugouListeningStatisticsPage extends ConsumerStatefulWidget {
  const KugouListeningStatisticsPage({
    required this.session,
    this.onOpenOfficial,
    this.initialPeriod = KugouListenPeriod.week,
    this.initialDate,
    super.key,
  });
  final PlatformSession session;
  final KugouOfficialPageOpener? onOpenOfficial;
  final KugouListenPeriod initialPeriod;
  final DateTime? initialDate;
  @override
  ConsumerState<KugouListeningStatisticsPage> createState() =>
      _KugouListeningStatisticsPageState();
}

class _KugouListeningStatisticsPageState
    extends _KugouProfileState<KugouListeningStatisticsPage> {
  KugouListenPeriod _period = KugouListenPeriod.week;
  late DateTime _date;
  @override
  PlatformSession get session => widget.session;
  @override
  void initState() {
    super.initState();
    _period = widget.initialPeriod;
    _date = _period.start(widget.initialDate ?? _latest);
  }

  @override
  void load(KugouListeningProfileReader reader) {
    // Empty reports have no grade_info of their own. Read the independent
    // official total for the identity header without inventing a period total.
    unawaited(reader.loadGrade());
    unawaited(
      _period == KugouListenPeriod.year &&
              !ref.read(kugouStatisticsSkinProvider).isMagazine
          ? reader.loadAnnualOverview()
          : reader.loadStatistics(_period, _date),
    );
  }

  DateTime get _latest => _period == KugouListenPeriod.year
      ? DateTime(
          math.min(
            KugouListeningProfileRepository.lastAnnualYear,
            ref.read(kugouListeningProfileClockProvider)().year - 1,
          ),
        )
      : _period.start(ref.read(kugouListeningProfileClockProvider)());
  DateTime get _oldest => _period == KugouListenPeriod.year
      ? DateTime(KugouListeningProfileRepository.firstAnnualYear)
      : _period.shift(_latest, switch (_period) {
          KugouListenPeriod.day => -29,
          KugouListenPeriod.week => -3,
          KugouListenPeriod.month => -5,
          KugouListenPeriod.year => 0,
        });
  void _select(KugouListenPeriod period) {
    setState(() {
      _period = period;
      _date = period == KugouListenPeriod.year
          ? _latest
          : period.start(ref.read(kugouListeningProfileClockProvider)());
    });
    final reader = _bound;
    if (reader != null) {
      load(reader);
    }
  }

  void _shift(int direction) {
    final next = _period.shift(_date, direction);
    if (next.isBefore(_oldest) || next.isAfter(_latest)) return;
    setState(() => _date = next);
    final reader = _bound;
    if (reader != null) {
      load(reader);
    }
  }

  Future<void> _chooseDate(BuildContext reportContext) async {
    final period = _period;
    final oldest = _oldest;
    final dates = <DateTime>[
      for (
        var date = _latest;
        !date.isBefore(oldest);
        date = period.shift(date, -1)
      )
        date,
    ];
    final date = await showLiquidGlassBottomSheet<DateTime>(
      context: reportContext,
      useSafeArea: true,
      builder: (_) =>
          _ReportDateChoices(period: period, dates: dates, selected: _date),
    );
    if (!mounted || date == null || period != _period || date == _date) return;
    setState(() => _date = date);
    final reader = _bound;
    if (reader != null) load(reader);
  }

  @override
  Widget build(BuildContext context) {
    final reader = bind();
    final skin = ref.watch(kugouStatisticsSkinProvider);
    // Magazine uses the published single-year archive. V2 uses the separate
    // annual overview. Switching skin must load the newly visible contract.
    ref.listen(kugouStatisticsSkinProvider, (previous, next) {
      if (_period == KugouListenPeriod.year && reader != null) load(reader);
    });
    Future<void> chooseSkin(BuildContext presentation) async {
      final chosen = await chooseKugouStatisticsSkin(
        presentation,
        skin,
        baseTheme: Theme.of(context),
      );
      if (chosen == null || !mounted) return;
      try {
        await ref.read(kugouStatisticsSkinProvider.notifier).select(chosen);
      } on Object {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline_rounded,
            title: '皮肤暂未保存，请重试',
            message: '',
          );
        }
      }
    }

    Widget contents(BuildContext context) {
      final state = reader?.statistics(_period, _date);
      final stats = state?.value;
      final annual = reader?.annualOverview;
      final isYear = _period == KugouListenPeriod.year;
      final isAnnualOverview = isYear && !skin.isMagazine;
      return _OfficialReportFrame(
        title: '听歌统计',
        loading: (isAnnualOverview ? annual?.loading : state?.loading) == true,
        headerAction: IconButton(
          tooltip: '听歌统计皮肤',
          onPressed: () => unawaited(chooseSkin(context)),
          icon: const Icon(CupertinoIcons.paintbrush, size: 21),
        ),
        onRefresh: reader == null
            ? null
            : () => isAnnualOverview
                  ? reader.loadAnnualOverview(force: true)
                  : reader.loadStatistics(_period, _date, force: true),
        children: reader == null
            ? const [_AccountChanged()]
            : [
                _OfficialPeriodControl(
                  period: _period,
                  date: _date,
                  onChanged: _select,
                  onChooseDate: () => unawaited(_chooseDate(context)),
                  onPrevious: _date.isAfter(_oldest) ? () => _shift(-1) : null,
                  onNext: _date.isBefore(_latest) ? () => _shift(1) : null,
                ),
                _ReportIdentity(
                  session: session,
                  totalSeconds:
                      stats?.totalSeconds ?? reader.grade.value?.seconds,
                ),
                _ReadFeedback(
                  report: true,
                  state: isAnnualOverview ? annual : state,
                  onRetry: () => isAnnualOverview
                      ? reader.loadAnnualOverview(force: true)
                      : reader.loadStatistics(_period, _date, force: true),
                  onReauthorize: () => reauthorizeOfficial(reader),
                ),
                if (isAnnualOverview && annual?.value != null) ...[
                  if (annual!.value!.years.isEmpty) const _Note('年度听歌报告将在年底揭晓'),
                  for (final year in annual.value!.years)
                    _AnnualSummaryCard(
                      session: session,
                      summary: year,
                      onOpenOfficial: widget.onOpenOfficial,
                    ),
                  _ReadTime(annual.value!.readAt),
                ],
                if (!isAnnualOverview && stats?.noListening == true)
                  _OfficialEmptyReport(period: _period, reader: reader),
                if (!isAnnualOverview &&
                    stats != null &&
                    !stats.noListening) ...[
                  _PeriodReportSections(
                    statistics: stats,
                    latest: _date == _latest,
                  ),
                  if (isYear && stats.rows('rank_style').isNotEmpty) ...[
                    const _SectionTitle('最爱曲风'),
                    _Panel(
                      child: Column(
                        children: [
                          for (final style in stats.rows('rank_style'))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text('${style['name'] ?? ''}'),
                              trailing: style['ratio'] == null
                                  ? null
                                  : Text('${style['ratio']}%'),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _ReadTime(stats.readAt),
                ],
                const SizedBox(height: 18),
                if (stats?.noListening != true)
                  _OfficialButton(
                    label: '查看完整官方报告与排行榜',
                    uri: _reportPage(_period, _date),
                    opener: widget.onOpenOfficial,
                  ),
              ],
      );
    }

    return KugouStatisticsAppearance(
      skin: skin,
      child: Theme(
        data: skin.theme(Theme.of(context)),
        child: Builder(
          builder: (context) => reader == null
              ? contents(context)
              : ListenableBuilder(
                  listenable: reader,
                  builder: (_, _) => contents(context),
                ),
        ),
      ),
    );
  }
}

/// The official year screen lists the years returned by song_count_stats.
/// Its minute totals are already normalized by the model, and the album wall
/// uses only covers belonging to those same returned songs.
class _AnnualSummaryCard extends StatelessWidget {
  const _AnnualSummaryCard({
    required this.session,
    required this.summary,
    required this.onOpenOfficial,
  });
  final KugouAnnualSummary summary;
  final PlatformSession session;
  final KugouOfficialPageOpener? onOpenOfficial;
  @override
  Widget build(BuildContext context) {
    final skin = KugouStatisticsAppearance.of(context);
    void openArchive() => Navigator.of(context).push(
      betaContentRoute<void>(
        KugouAnnualReportPage(
          session: session,
          summary: summary,
          onOpenOfficial: onOpenOfficial,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: _ReportSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                Text(
                  '${summary.year}年',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Text('听歌', style: TextStyle(fontSize: 16)),
                Text(
                  summary.seconds == null
                      ? '官方暂未返回时长'
                      : kugouDuration(summary.seconds),
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                    color: skin.accent,
                  ),
                ),
                TextButton(
                  onPressed: openArchive,
                  child: const Text('收听榜 ›', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            _ReportCoverWall(
              songs: summary.songs,
              count: summary.songCount,
              annual: true,
            ),
            const Divider(height: 20),
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: skin.ink,
              ),
              onPressed: openArchive,
              child: Row(
                children: [
                  const Icon(CupertinoIcons.music_albums, size: 34),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${summary.year}年度听歌报告',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '重温我的${summary.year}听歌回忆',
                          style: TextStyle(fontSize: 12, color: skin.mutedInk),
                        ),
                      ],
                    ),
                  ),
                  const Icon(CupertinoIcons.chevron_right, size: 13),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A native detail view of the account's published annual archive. All blocks
/// use the same guarded reader as the period reports and the selected local
/// appearance. Missing archive fields do not become synthetic zero values.
class KugouAnnualReportPage extends ConsumerStatefulWidget {
  const KugouAnnualReportPage({
    required this.session,
    required this.summary,
    this.onOpenOfficial,
    super.key,
  });
  final PlatformSession session;
  final KugouAnnualSummary summary;
  final KugouOfficialPageOpener? onOpenOfficial;
  @override
  ConsumerState<KugouAnnualReportPage> createState() =>
      _KugouAnnualReportPageState();
}

class _KugouAnnualReportPageState
    extends _KugouProfileState<KugouAnnualReportPage> {
  @override
  PlatformSession get session => widget.session;
  DateTime get date => DateTime(widget.summary.year);
  @override
  void load(KugouListeningProfileReader reader) =>
      unawaited(reader.loadStatistics(KugouListenPeriod.year, date));
  @override
  Widget build(BuildContext context) {
    final reader = bind();
    final skin = ref.watch(kugouStatisticsSkinProvider);
    return KugouStatisticsAppearance(
      skin: skin,
      child: Theme(
        data: skin.theme(Theme.of(context)),
        child: Builder(
          builder: (context) {
            Widget contents() {
              final state = reader?.statistics(KugouListenPeriod.year, date);
              final stats = state?.value;
              final songs = stats?.rows('rank_song') ?? const [];
              final singers = stats?.rows('rank_singer') ?? const [];
              final styles = stats?.rows('rank_style') ?? const [];
              return _OfficialReportFrame(
                title: '${widget.summary.year}年度听歌报告',
                loading: state?.loading == true,
                onRefresh: reader == null
                    ? null
                    : () => reader.loadStatistics(
                        KugouListenPeriod.year,
                        date,
                        force: true,
                      ),
                children: reader == null
                    ? const [_AccountChanged()]
                    : [
                        _ReportIdentity(
                          session: session,
                          totalSeconds:
                              stats?.totalSeconds ??
                              reader.grade.value?.seconds,
                        ),
                        _ReadFeedback(
                          report: true,
                          state: state,
                          onRetry: () => reader.loadStatistics(
                            KugouListenPeriod.year,
                            date,
                            force: true,
                          ),
                          onReauthorize: () => reauthorizeOfficial(reader),
                        ),
                        _Panel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _eyebrow(context, '${widget.summary.year}年的音乐时光'),
                              const SizedBox(height: 8),
                              Text(
                                kugouDuration(
                                  stats?.seconds ?? widget.summary.seconds,
                                ),
                                style: const TextStyle(
                                  fontSize: MusicTypography.largeTitleSize,
                                  fontWeight: MusicTypography.titleWeight,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 20,
                                runSpacing: 8,
                                children: [
                                  Text(
                                    '听过${stats?.songCount ?? widget.summary.songCount}首歌曲',
                                  ),
                                  if (stats?.days != null)
                                    Text('陪伴${stats!.days}天'),
                                ],
                              ),
                              if (stats != null) ...[
                                const SizedBox(height: 12),
                                _ReadTime(stats.readAt),
                              ],
                            ],
                          ),
                        ),
                        if (songs.isNotEmpty) ...[
                          const _SectionTitle('年度歌曲'),
                          _Panel(
                            child: Column(
                              children: [
                                for (var i = 0; i < songs.length; i++)
                                  _RankSong(row: songs[i], rank: i + 1),
                              ],
                            ),
                          ),
                        ],
                        if (singers.isNotEmpty) ...[
                          const _SectionTitle('年度歌手'),
                          _Panel(
                            child: Column(
                              children: [
                                for (final singer in singers)
                                  _RankSinger(row: singer),
                              ],
                            ),
                          ),
                        ],
                        if (styles.isNotEmpty) ...[
                          const _SectionTitle('年度音乐口味'),
                          _Panel(
                            child: Column(
                              children: [
                                for (final style in styles)
                                  if (style['name'] != null)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 7,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text('${style['name']}'),
                                          ),
                                          if (num.tryParse(
                                                '${style['ratio']}',
                                              ) !=
                                              null)
                                            Text('${style['ratio']}%'),
                                        ],
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        _OfficialButton(
                          label: '在酷狗查看原版年度报告',
                          uri: _reportPage(KugouListenPeriod.year, date),
                          opener: widget.onOpenOfficial,
                        ),
                      ],
              );
            }

            return reader == null
                ? contents()
                : ListenableBuilder(
                    listenable: reader,
                    builder: (_, _) => contents(),
                  );
          },
        ),
      ),
    );
  }
}

class KugouListeningGradePage extends ConsumerStatefulWidget {
  const KugouListeningGradePage({
    required this.session,
    this.onOpenOfficial,
    this.initialRank = KugouGradeRank.global,
    super.key,
  });
  final PlatformSession session;
  final KugouOfficialPageOpener? onOpenOfficial;
  final KugouGradeRank initialRank;
  @override
  ConsumerState<KugouListeningGradePage> createState() =>
      _KugouListeningGradePageState();
}

class _KugouListeningGradePageState
    extends _KugouProfileState<KugouListeningGradePage> {
  @override
  PlatformSession get session => widget.session;
  @override
  void load(KugouListeningProfileReader reader) =>
      unawaited(reader.loadGrade());
  @override
  Widget build(BuildContext context) {
    final reader = bind();
    Widget contents() {
      final grade = reader?.grade.value;
      final points = grade?.points;
      final target = grade?.nextPoints;
      final remainingPoints =
          points != null && target != null && target > points
          ? target - points
          : null;
      return _KugouProfileFrame(
        title: '听歌等级',
        session: session,
        gradeLayout: true,
        showIdentity: false,
        loading: reader?.grade.loading == true,
        onRefresh: reader == null
            ? null
            : () async {
                await Future.wait([reader.loadGrade(force: true)]);
              },
        tailSlivers: reader == null
            ? const []
            : [
                _KugouGradeRanks(
                  key: ObjectKey(reader),
                  reader: reader,
                  initialKind: widget.initialRank,
                  onOpenOfficial: widget.onOpenOfficial,
                ),
              ],
        children: reader == null
            ? const [_AccountChanged()]
            : [
                ListeningLevelIdentity(
                  name: session.nickname.isEmpty ? '酷狗用户' : session.nickname,
                  avatar: session.avatarUrl,
                  platform: '酷狗音乐',
                ),
                const SizedBox(height: 20),
                _ReadFeedback(
                  state: reader.grade,
                  onRetry: () => reader.loadGrade(force: true),
                ),
                if (grade != null) ...[
                  ListeningLevelCard(
                    level: grade.level,
                    nextLevel: grade.nextLevel,
                    accent: kugouLevelAccent,
                    progress: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (points != null)
                          ListeningLevelFact(
                            label: '听歌值',
                            value: target == null
                                ? '$points'
                                : '$points / $target',
                          ),
                        if (grade.progress case final double progress) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: progress,
                            minHeight: 7,
                            color: listeningLevelInk(context, kugouLevelAccent),
                            backgroundColor: kugouLevelAccent.withValues(
                              alpha: .17,
                            ),
                            borderRadius: BorderRadius.circular(8),
                            semanticsLabel: '升级进度',
                          ),
                        ],
                      ],
                    ),
                    requirements: [
                      if (remainingPoints case final int remaining) ...[
                        ListeningLevelFact(
                          label: '升级还需',
                          value: '$remaining 听歌值',
                        ),
                        const SizedBox(height: 8),
                      ],
                      _ReadTime(grade.readAt),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const _SectionTitle('听歌数据'),
                  ListeningLevelMetrics(
                    vertical: true,
                    entries: [
                      if (grade.seconds != null)
                        (label: '累计听歌', value: kugouDuration(grade.seconds)),
                      (label: '乐龄', value: grade.musicAge ?? '官方暂未返回'),
                      if (grade.speed != null)
                        (label: '官方加速', value: '${grade.speed}倍'),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => _openOfficial(
                        context,
                        widget.onOpenOfficial,
                        _gradeRules,
                      ),
                      child: const Text('等级规则 ›'),
                    ),
                    TextButton(
                      onPressed: () => _openOfficial(
                        context,
                        widget.onOpenOfficial,
                        _gradePage,
                      ),
                      child: const Text('官方等级详情 ›'),
                    ),
                  ],
                ),
              ],
      );
    }

    return reader == null
        ? contents()
        : ListenableBuilder(listenable: reader, builder: (_, _) => contents());
  }
}

class _GradeRankCache {
  final rows = <Map<String, dynamic>>[];
  KugouGradeRanking? snapshot;
  bool loading = false;
  String? error;
  // 无法确认的写入先锁住；成功重读后才开放下一次操作。
  final uncertainLikes = <String>{};
}

/// 榜单单独持有分页与操作状态，切换榜单不清空已读内容或混入好友收听榜。
class _KugouGradeRanks extends StatefulWidget {
  const _KugouGradeRanks({
    required this.reader,
    this.onOpenOfficial,
    this.initialKind = KugouGradeRank.global,
    super.key,
  });
  final KugouListeningProfileReader reader;
  final KugouOfficialPageOpener? onOpenOfficial;
  final KugouGradeRank initialKind;
  @override
  State<_KugouGradeRanks> createState() => _KugouGradeRanksState();
}

class _KugouGradeRanksState extends State<_KugouGradeRanks> {
  KugouGradeRank _kind = KugouGradeRank.global;
  final _cache = {
    for (final kind in KugouGradeRank.values) kind: _GradeRankCache(),
  };
  final _writing = <String>{};
  bool _cityBusy = false, _cityUncertain = false, _cityChoosing = false;
  KugouRankingCities? _cities;
  String? _message;
  KugouListeningProfileReader get reader => widget.reader;
  bool get _current => mounted && reader.belongsTo(reader.owner);
  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind;
    unawaited(_load(_kind));
  }

  Future<void> _load(KugouGradeRank kind, {bool next = false}) async {
    final state = _cache[kind]!;
    if (!_current || state.loading) {
      return;
    }
    final page = next ? (state.snapshot?.page ?? 0) + 1 : 1;
    setState(() {
      state.loading = true;
      state.error = null;
    });
    try {
      final data = await reader.repository.ranking(
        reader.owner,
        kind,
        page: page,
      );
      if (!_current) {
        return;
      }
      setState(() {
        if (!next) {
          state.rows.clear();
        }
        // 服务分页重复项只保留一份；不推造总数或下一页游标。
        final ids = state.rows.map((row) => '${row['userid']}').toSet();
        state.rows.addAll(
          data.items.where((row) => ids.add('${row['userid']}')),
        );
        state.snapshot = data;
        if (!next) {
          state.uncertainLikes.clear();
          _cityUncertain = false;
        }
      });
    } catch (_) {
      if (_current) {
        setState(() => state.error = '榜单资料读取失败，请重试；已取得的内容保留。');
      }
    } finally {
      if (_current) {
        setState(() => state.loading = false);
      }
    }
  }

  Future<void> _like(KugouGradeRank kind, Map<String, dynamic> row) async {
    final id = '${row['userid'] ?? ''}', key = '${kind.code}:${row['userid']}';
    final state = _cache[kind]!;
    if (!_current ||
        _writing.contains(key) ||
        state.uncertainLikes.contains(id)) {
      return;
    }
    final liked =
        row['is_liked_today'] == true || '${row['is_liked_today']}' == '1';
    setState(() {
      _writing.add(key);
      _message = null;
    });
    try {
      await reader.repository.setRankLiked(
        reader.owner,
        kind,
        id,
        liked: !liked,
      );
      if (!_current) {
        return;
      }
      // 接受回执后更新可见状态；稍后的重读仍以服务为准。
      setState(() {
        row['is_liked_today'] = !liked;
        final count = kugouNonnegative(row['like_num']);
        if (count != null) {
          row['like_num'] = math.max(0, count + (liked ? -1 : 1));
        }
        if ('${state.snapshot?.self['userid']}' == id) {
          state.snapshot?.raw['self_info'] = row;
        }
      });
    } catch (_) {
      if (_current) {
        setState(() {
          state.uncertainLikes.add(id);
          _message = '点赞状态尚未确认，请先刷新榜单核对后再操作。';
        });
      }
    } finally {
      if (_current) {
        setState(() => _writing.remove(key));
      }
    }
  }

  Future<void> _chooseCity() async {
    if (!_current || _cityBusy || _cityChoosing || _cityUncertain) {
      return;
    }
    setState(() {
      _cityBusy = true;
      _message = null;
    });
    try {
      _cities ??= await reader.repository.rankingCities(reader.owner);
      if (!mounted || !_current) {
        return;
      }
      if (_cities!.provinces.isEmpty) {
        setState(() => _message = '酷狗暂未返回可选地区，请稍后重试。');
        return;
      }
      final area = _cache[_kind]!.snapshot?.area ?? const <String, dynamic>{};
      final updateAt = kugouNonnegative(area['next_updatetime']);
      final nowSeconds =
          reader.repository.clock().millisecondsSinceEpoch ~/ 1000;
      if (updateAt != null && updateAt > nowSeconds) {
        final date = DateTime.fromMillisecondsSinceEpoch(updateAt * 1000);
        setState(
          () => _message =
              '当前地区暂不能修改，官方下次可修改日期为${date.year}年${date.month}月${date.day}日。',
        );
        return;
      }
      setState(() {
        _cityBusy = false;
        _cityChoosing = true;
      });
      final choice = await Navigator.of(context).push<Map<String, dynamic>>(
        betaContentRoute(_RankingCityPicker(catalog: _cities!)),
      );
      if (!mounted || !_current || choice == null) {
        return;
      }
      final label = '${choice['full_name'] ?? choice['name'] ?? ''}';
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: const Text('确认榜单地区', style: MusicTypography.titleEmphasis),
          content: Text('设为$label？酷狗规定90天内只可修改一次地区。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('返回修改', style: MusicTypography.regularText),
            ),
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('确认提交', style: MusicTypography.regularText),
            ),
          ],
        ),
      );
      if (!_current || confirmed != true) {
        return;
      }
      setState(() => _cityBusy = true);
      try {
        await reader.repository.setRankingCity(
          reader.owner,
          '${choice['area_code'] ?? ''}',
        );
        if (!_current) {
          return;
        }
        setState(() {
          _message = '榜单地区已提交，正在读取官方结果。';
          _cityUncertain = true;
        });
      } catch (_) {
        if (!_current) {
          return;
        }
        setState(() {
          _message = '地区提交结果尚未确认，请先刷新榜单核对，暂不重复提交。';
          _cityUncertain = true;
        });
      }
      await _load(_kind);
    } catch (_) {
      if (_current) {
        setState(() => _message = '可选地区读取失败，请重试。');
      }
    } finally {
      if (_current) {
        setState(() {
          _cityBusy = false;
          _cityChoosing = false;
        });
      }
    }
  }

  Widget _row(
    Map<String, dynamic> row, {
    required bool mine,
    required int fallback,
  }) {
    final id = '${row['userid'] ?? ''}', key = '${_kind.code}:${row['userid']}';
    final rank = kugouNonnegative(row['rank']);
    final points = kugouNonnegative(row['p_current_point']);
    final distance = kugouNonnegative(row['rank_distance']);
    final likes = kugouNonnegative(row['like_num']);
    final liked =
        row['is_liked_today'] == true || '${row['is_liked_today']}' == '1';
    final blocked = _cache[_kind]!.uncertainLikes.contains(id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 32,
                child: Text(
                  rank != null && rank > 0
                      ? '$rank'
                      : mine
                      ? '—'
                      : '$fallback',
                  style: const TextStyle(
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
              ),
              PlatformAvatar(
                url: PlatformSession.picture(row['avatar']),
                size: 42,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${row['nickname'] ?? '酷狗用户'}${mine ? ' · 我' : ''}',
                      style: const TextStyle(
                        fontWeight: MusicTypography.titleWeight,
                      ),
                    ),
                    Text(
                      points == null ? '听歌值暂未返回' : '听歌值 $points',
                      style: const TextStyle(
                        fontSize: MusicTypography.footnoteSize,
                      ),
                    ),
                    if (mine && (rank == null || rank == 0))
                      Text(
                        distance == null ? '未上榜' : '还差$distance上榜',
                        style: const TextStyle(
                          fontSize: MusicTypography.captionSize,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: ValueKey('kugou-level-like-${_kind.code}-$id'),
              onPressed:
                  _writing.contains(key) || blocked || int.tryParse(id) == null
                  ? null
                  : () => _like(_kind, row),
              icon: _writing.contains(key)
                  ? const BetaActivityIndicator(radius: 8)
                  : Icon(
                      liked
                          ? CupertinoIcons.hand_thumbsup_fill
                          : CupertinoIcons.hand_thumbsup,
                      size: 19,
                    ),
              label: Text(blocked ? '先刷新核对' : '${likes ?? '—'}'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _cache[_kind]!, snapshot = _cache[_kind]!.snapshot;
    final area = snapshot?.area ?? const <String, dynamic>{};
    final label =
        _kind == KugouGradeRank.province && area['province_name'] != null
        ? '${area['province_name']}月榜'
        : _kind == KugouGradeRank.city && area['city_name'] != null
        ? '${area['city_name']}周榜'
        : _kind.label;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _SectionTitle('听歌等级排行榜'),
              SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<KugouGradeRank>(
                  groupValue: _kind,
                  padding: const EdgeInsets.all(3),
                  children: {
                    for (final kind in KugouGradeRank.values)
                      kind: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 9,
                          horizontal: 3,
                        ),
                        child: Text(
                          kind.label,
                          key: ValueKey('kugou-grade-rank-${kind.code}'),
                        ),
                      ),
                  },
                  onValueChanged: (kind) {
                    if (kind == null || kind == _kind) return;
                    setState(() => _kind = kind);
                    if (_cache[kind]!.snapshot == null) unawaited(_load(kind));
                  },
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _cityBusy || _cityChoosing || _cityUncertain
                        ? null
                        : _chooseCity,
                    icon: _cityBusy
                        ? const BetaActivityIndicator(radius: 8)
                        : const Icon(CupertinoIcons.location, size: 18),
                    label: const Text('榜单地区'),
                  ),
                  TextButton(
                    onPressed: state.loading ? null : () => _load(_kind),
                    child: const Text('刷新榜单'),
                  ),
                  TextButton(
                    onPressed: () => _openOfficial(
                      context,
                      widget.onOpenOfficial,
                      _rankRules,
                    ),
                    child: const Text('榜单规则'),
                  ),
                ],
              ),
              if (_message != null) _Note(_message!),
              if (state.error != null) _Note(state.error!),
              if (snapshot != null) ...[
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: MusicTypography.headingSize,
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                if (snapshot.periodEndTime != null)
                  _Note(_settlementDate(snapshot.periodEndTime!)),
                if (snapshot.self.isNotEmpty)
                  _Panel(child: _row(snapshot.self, mine: true, fallback: 0)),
                if (state.rows.isEmpty)
                  _Note(
                    _kind != KugouGradeRank.global && area['city_name'] == null
                        ? '请先设置榜单地区'
                        : '官方暂未返回排名',
                  ),
              ],
            ],
          ),
        ),
        // 真正的Sliver按可见区域构建；连续续页不会把全部榜单塞进一个Column。
        SliverList.builder(
          itemCount: state.rows.length,
          itemBuilder: (context, index) => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _Panel(
              child: _row(state.rows[index], mine: false, fallback: index + 1),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (snapshot != null)
                Padding(
                  padding: const EdgeInsets.only(top: 15),
                  child: _ReadTime(snapshot.readAt),
                ),
              if (state.loading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: BetaActivityIndicator()),
                ),
              if (!state.loading &&
                  snapshot?.hasMore(state.rows.length) == true)
                TextButton(
                  onPressed: () => _load(_kind, next: true),
                  child: const Text('加载更多排名'),
                ),
              if (!state.loading && snapshot == null)
                TextButton(
                  onPressed: () => _load(_kind),
                  child: const Text('读取榜单'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _settlementDate(int seconds) {
    final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${time.year}年${time.month}月${time.day}日 ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}结榜';
  }
}

class _RankingCityPicker extends StatefulWidget {
  const _RankingCityPicker({required this.catalog});
  final KugouRankingCities catalog;
  @override
  State<_RankingCityPicker> createState() => _RankingCityPickerState();
}

class _RankingCityPickerState extends State<_RankingCityPicker> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final rows = <({Map<String, dynamic> city, String province})>[];
    for (final province in widget.catalog.provinces) {
      for (final city in KugouRankingCities.cities(province)) {
        final text =
            '${province['name'] ?? ''} ${city['name'] ?? ''} ${city['full_name'] ?? ''}';
        if (text.contains(_query.trim())) {
          rows.add((city: city, province: '${province['name'] ?? ''}'));
        }
      }
    }
    return BetaMusicChromeCover(
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const BetaGlassBackButton(),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        '选择榜单地区',
                        style: TextStyle(
                          fontSize: MusicTypography.sectionTitleSize,
                          fontWeight: MusicTypography.titleWeight,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: CupertinoTextField(
                  contextMenuBuilder: buildBetaEditingMenu,
                  selectionControls: mestingTextSelectionControls,
                  prefix: const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Icon(CupertinoIcons.search, size: 20),
                  ),
                  clearButtonMode: OverlayVisibilityMode.editing,
                  padding: const EdgeInsets.all(10),
                  placeholder: '搜索省份或城市',
                  onChanged: (text) => setState(() => _query = text),
                ),
              ),
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text('90天内只可修改一次地区，选择后会再次确认。'),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    return ListTile(
                      title: Text('${row.city['name'] ?? ''}'),
                      subtitle: Text(row.province),
                      onTap: () => Navigator.pop(context, row.city),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class KugouMusicAgePage extends ConsumerStatefulWidget {
  const KugouMusicAgePage({required this.session, super.key});
  final PlatformSession session;
  @override
  ConsumerState<KugouMusicAgePage> createState() => _KugouMusicAgePageState();
}

class _KugouMusicAgePageState extends _KugouProfileState<KugouMusicAgePage> {
  @override
  PlatformSession get session => widget.session;
  @override
  void load(KugouListeningProfileReader reader) =>
      unawaited(reader.loadGrade());
  @override
  Widget build(BuildContext context) {
    final reader = bind();
    Widget contents() => _KugouProfileFrame(
      title: '乐龄',
      session: session,
      showIdentity: reader != null,
      loading: reader?.grade.loading == true,
      onRefresh: reader == null ? null : () => reader.loadGrade(force: true),
      children: reader == null
          ? const [_AccountChanged()]
          : [
              _ReadFeedback(
                state: reader.grade,
                onRetry: () => reader.loadGrade(force: true),
                onReauthorize: () => reauthorizeOfficial(reader),
              ),
              _Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _eyebrow(context, '在酷狗相伴'),
                    const SizedBox(height: 12),
                    Text(
                      reader.grade.value?.musicAge ?? '官方暂未返回乐龄资料',
                      style: const TextStyle(
                        fontSize: MusicTypography.largeTitleSize,
                        fontWeight: MusicTypography.titleWeight,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('乐龄按酷狗账号注册时间与官方服务器时间，依官方等级页的30天/月、360天/年规则计算。'),
                    if (reader.grade.value != null) ...[
                      const SizedBox(height: 16),
                      _ReadTime(reader.grade.value!.readAt),
                    ],
                  ],
                ),
              ),
            ],
    );
    return reader == null
        ? contents()
        : ListenableBuilder(listenable: reader, builder: (_, _) => contents());
  }
}

class _KugouProfileFrame extends StatelessWidget {
  const _KugouProfileFrame({
    required this.title,
    required this.session,
    required this.children,
    required this.loading,
    this.showIdentity = true,
    this.gradeLayout = false,
    this.tailSlivers = const [],
    this.onRefresh,
  });
  final String title;
  final PlatformSession session;
  final List<Widget> children;
  final bool loading, showIdentity, gradeLayout;
  final List<Widget> tailSlivers;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context) => BetaMusicChromeCover(
    child: Scaffold(
      backgroundColor:
          gradeLayout && Theme.of(context).brightness == Brightness.light
          ? Colors.white
          : Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Row(
                children: [
                  const BetaGlassBackButton(),
                  SizedBox(width: gradeLayout ? 8 : 14),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      textAlign: gradeLayout
                          ? TextAlign.center
                          : TextAlign.start,
                      style: TextStyle(
                        fontSize: gradeLayout
                            ? MusicTypography.bodySize
                            : MediaQuery.textScalerOf(context).scale(14) > 21
                            ? MusicTypography.headingSize
                            : MusicTypography.titleSize,
                        fontWeight: MusicTypography.titleWeight,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  BetaGlassButton(
                    width: 48,
                    height: 48,
                    label: '刷新',
                    loading: loading,
                    onPressed: onRefresh == null
                        ? null
                        : () => unawaited(onRefresh!()),
                    child: const Icon(CupertinoIcons.refresh, size: 21),
                  ),
                ],
              ),
            ),
            Expanded(
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  if (onRefresh != null)
                    CupertinoSliverRefreshControl(onRefresh: onRefresh),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 32),
                    sliver: SliverList.list(
                      children: [
                        if (showIdentity)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 22),
                            child: Row(
                              children: [
                                PlatformAvatar(
                                  url: session.avatarUrl,
                                  size: 48,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    session.nickname.isEmpty
                                        ? '酷狗用户'
                                        : session.nickname,
                                    style: const TextStyle(
                                      fontSize: MusicTypography.headingSize,
                                      fontWeight: MusicTypography.titleWeight,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ...children,
                      ],
                    ),
                  ),
                  if (tailSlivers.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(22, 0, 22, 32),
                      sliver: SliverMainAxisGroup(slivers: tailSlivers),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (KugouStatisticsAppearance.maybeOf(context) != null) {
      return _ReportSurface(child: child);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(
          KugouStatisticsAppearance.of(context) == KugouStatisticsSkin.magazine
              ? 18
              : 26,
        ),
        border: Border.all(
          color: Theme.of(
            context,
          ).colorScheme.outlineVariant.withValues(alpha: .35),
        ),
      ),
      child: child,
    );
  }
}

Widget _eyebrow(BuildContext context, String label) => Text(
  label,
  style: TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: MusicTypography.subheadlineSize,
  ),
);

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 25, bottom: 12),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: MusicTypography.sectionTitleSize,
        fontWeight: MusicTypography.titleWeight,
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      text,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.5,
      ),
    ),
  );
}

class _ReadTime extends StatelessWidget {
  const _ReadTime(this.time);
  final DateTime time;
  @override
  Widget build(BuildContext context) => Text(
    '官方资料 · ${time.month}月${time.day}日 ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}读取',
    style: TextStyle(
      fontSize: MusicTypography.captionSize,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _AccountChanged extends StatelessWidget {
  const _AccountChanged();
  @override
  Widget build(BuildContext context) => const _Note('当前酷狗账号已变化，请返回个人页后重新打开。');
}

class _ReadFeedback extends StatelessWidget {
  const _ReadFeedback({
    required this.state,
    required this.onRetry,
    this.report = false,
    this.onReauthorize,
  });
  final KugouProfileRead<Object?>? state;
  final Future<void> Function() onRetry;
  final bool report;
  final Future<void> Function()? onReauthorize;
  @override
  Widget build(BuildContext context) {
    if (state?.loading == true && state?.value == null) {
      if (report) {
        return MusicSkeletonLoading(
          label: '听歌统计',
          onRetry: () => unawaited(onRetry()),
          child: const _ReportLoading(),
        );
      }
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(child: BetaActivityIndicator()),
      );
    }
    if (state?.error == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${state!.error}${state!.value != null ? '，已保留上次官方结果。' : ''}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (state!.loginRequired && onReauthorize != null)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(vertical: 10),
              onPressed: state!.loading
                  ? null
                  : () => unawaited(onReauthorize!()),
              child: const Text('重新验证酷狗登录'),
            ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: state!.loading ? null : () => unawaited(onRetry()),
            child: const Text('重试这项资料'),
          ),
        ],
      ),
    );
  }
}

class _OfficialButton extends StatelessWidget {
  const _OfficialButton({
    required this.label,
    required this.uri,
    required this.opener,
  });
  final String label;
  final Uri uri;
  final KugouOfficialPageOpener? opener;
  @override
  Widget build(BuildContext context) => BetaGlassButton(
    height: math.max(52, MediaQuery.textScalerOf(context).scale(15) * 2.4),
    label: label,
    onPressed: () => _openOfficial(context, opener, uri),
    child: Text(label, textAlign: TextAlign.center),
  );
}

Future<void> _openOfficial(
  BuildContext context,
  KugouOfficialPageOpener? opener,
  Uri uri,
) async {
  try {
    if (opener == null) {
      throw StateError('Official page unavailable');
    }
    await opener(uri);
    return;
  } catch (_) {
    if (!context.mounted) {
      return;
    }
    await showCupertinoDialog<void>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: const Text('官方页面未能打开', style: MusicTypography.titleEmphasis),
        content: const Text('请检查网络并重试；如提示授权失效，请重新验证酷狗登录。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('知道了', style: MusicTypography.regularText),
          ),
        ],
      ),
    );
  }
}

class _RankSong extends StatelessWidget {
  const _RankSong({required this.row, required this.rank});
  final Map<String, dynamic> row;
  final int rank;
  @override
  Widget build(BuildContext context) {
    final song = kugouObject(row['song_info']);
    final cover = PlatformSession.picture(song['cover']);
    final count = kugouNonnegative(row['count']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 25,
            child: Text(
              '$rank',
              style: const TextStyle(fontWeight: MusicTypography.titleWeight),
            ),
          ),
          if (cover.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: ArtworkImage(uri: cover, width: 44, height: 44),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${song['name'] ?? '歌曲名称暂未返回'}',
                  style: const TextStyle(
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                if ('${song['singer_name'] ?? ''}'.isNotEmpty)
                  Text(
                    '${song['singer_name']}',
                    style: TextStyle(
                      fontSize: MusicTypography.footnoteSize,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (count != null)
                  Text(
                    '收听$count次',
                    style: TextStyle(
                      fontSize: MusicTypography.captionSize,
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
}

class _RankSinger extends StatelessWidget {
  const _RankSinger({required this.row});
  final Map<String, dynamic> row;
  @override
  Widget build(BuildContext context) {
    final singer = kugouObject(row['singer_info']);
    final count = kugouNonnegative(row['total']);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: PlatformAvatar(url: PlatformSession.picture(singer['avatar'])),
      title: Text('${singer['name'] ?? '歌手名称暂未返回'}'),
      subtitle: count == null ? null : Text('收听$count次'),
    );
  }
}
