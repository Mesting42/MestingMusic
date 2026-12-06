import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../domain/platform_session.dart';
import '../netease/netease_account_overview.dart';
import '../netease/netease_personal_connections_page.dart';
import '../netease/netease_user_providers.dart';
import '../netease/netease_profile_cache.dart';
import '../netease/footprint/official_footprint.dart';
import '../netease/footprint/official_footprint_providers.dart';
import '../netease/footprint/official_footprint_reader.dart';
import '../netease/footprint/listening_footprint_page.dart';
import '../../themes/music_typography.dart';

/// Small independent subscription boundary: changes to relation totals or a
/// duration read never rebuild the long personal library or its glass layers.
class NeteasePersonalStatistics extends ConsumerStatefulWidget {
  const NeteasePersonalStatistics({
    required this.session,
    this.desktop = false,
    super.key,
  });
  final PlatformSession session;
  final bool desktop;
  @override
  ConsumerState<NeteasePersonalStatistics> createState() =>
      _NeteasePersonalStatisticsState();
}

class _NeteasePersonalStatisticsState
    extends ConsumerState<NeteasePersonalStatistics> {
  OfficialFootprintReader? _requestedReader;
  String? _requestDay;
  bool? _profileVisible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.desktop) return;
    final visible =
        BetaTabVisibility.selectedOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final revisiting = _profileVisible == false && visible;
    _profileVisible = visible;
    if (!visible) _requestedReader = null;
    if (!revisiting) return;
    final owner = widget.session.ownerId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _profileVisible != true ||
          widget.session.ownerId != owner) {
        return;
      }
      final cache = ref.read(neteaseProfileCacheProvider);
      if (cache == null) return;
      if (cache.isStale(owner, NeteaseProfileField.relations)) {
        ref.invalidate(neteasePersonalStatsProvider);
      }
      if (cache.isStale(owner, NeteaseProfileField.level)) {
        ref.invalidate(neteaseProfileLevelProvider(owner));
      }
    });
  }

  void _scheduleTotal(OfficialFootprintReader? reader) {
    if (reader == null ||
        _profileVisible == false ||
        !TickerMode.valuesOf(context).enabled) {
      _requestedReader = null;
      return;
    }
    final now = ref.read(officialFootprintClockProvider)();
    final saved = reader.total.readAt;
    if (widget.desktop && saved != null) {
      final age = now.difference(saved);
      if (!age.isNegative && age < neteaseProfileCacheLifetime) return;
    }
    final day = footprintDay(now);
    if (identical(reader, _requestedReader) && day == _requestDay) return;
    _requestedReader = reader;
    _requestDay = day;
    // Avoid changing a ChangeNotifier during the widget build. The account
    // provider disposes old readers and their late responses on a switch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(reader, ref.read(officialFootprintReaderProvider))) {
        unawaited(reader.refreshTotalOnly());
      }
    });
  }

  void _push(Widget page) =>
      Navigator.of(context).push(betaContentRoute<void>(page));

  @override
  Widget build(BuildContext context) {
    final relations = ref.watch(neteasePersonalStatsProvider);
    final stats = relations.value?.ownerId == widget.session.ownerId
        ? relations.value
        : null;
    final level = widget.desktop
        ? ref.watch(neteaseProfileLevelProvider(widget.session.ownerId)).value
        : ref.watch(neteaseAccountOverviewProvider).value?.level?.level;
    final reader = ref.watch(officialFootprintReaderProvider);
    _scheduleTotal(reader);
    Widget row() {
      final total = reader?.total;
      final seconds = total?.value;
      final durationHelp = seconds == null
          ? total?.failed == true
                ? '官方总时长读取失败，打开后重试'
                : '官方总时长尚未读取'
          : '官方总时长 ${officialDuration(seconds)}'
                '${total?.failed == true ? '，刷新失败，保留上次结果' : ''}';
      final metrics = [
        _metric(
          'following',
          '${stats?.following ?? '—'}',
          '关注',
          relations.hasError ? '关注数读取失败，打开关注列表重试' : '查看关注',
          () => openNeteasePersonalConnections(
            context,
            ownerId: widget.session.ownerId,
            initialFollowers: false,
          ),
        ),
        _metric(
          'followers',
          '${stats?.followers ?? '—'}',
          '粉丝',
          relations.hasError ? '粉丝数读取失败，打开粉丝列表重试' : '查看粉丝',
          () => openNeteasePersonalConnections(
            context,
            ownerId: widget.session.ownerId,
            initialFollowers: true,
          ),
        ),
        _metric(
          'level',
          level == null ? 'Lv.—' : 'Lv.$level',
          '',
          '查看网易云等级',
          () => _push(const NeteaseAccountOverviewPage()),
          desktopLabel: '等级',
        ),
        _metric(
          'duration',
          seconds == null ? '—' : '${seconds ~/ 3600}',
          '小时',
          durationHelp,
          () => _push(const NeteaseListeningFootprintPage()),
          desktopLabel: '听歌小时',
        ),
      ];
      if (!widget.desktop) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            key: const ValueKey('netease-personal-statistics'),
            children: [for (final metric in metrics) Expanded(child: metric)],
          ),
        );
      }
      return LayoutBuilder(
        key: const ValueKey('netease-personal-statistics'),
        builder: (context, area) {
          final large = MediaQuery.textScalerOf(context).scale(14) > 21;
          if (area.maxWidth < 235 || large) {
            return Wrap(
              children: [
                for (final metric in metrics)
                  SizedBox(width: area.maxWidth / 2, child: metric),
              ],
            );
          }
          return Row(
            children: [
              for (var i = 0; i < metrics.length; i++) ...[
                if (i > 0)
                  SizedBox(
                    height: 32,
                    child: VerticalDivider(
                      width: 1,
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                Expanded(child: metrics[i]),
              ],
            ],
          );
        },
      );
    }

    return reader == null
        ? row()
        : ListenableBuilder(listenable: reader, builder: (_, _) => row());
  }

  Widget _metric(
    String id,
    String value,
    String unit,
    String help,
    VoidCallback action, {
    String? desktopLabel,
  }) {
    final colors = Theme.of(context).colorScheme;
    final themeText = Theme.of(context).textTheme.bodyMedium;
    final desktop = widget.desktop;
    final label = desktop ? desktopLabel ?? unit : unit;
    final textStyle = TextStyle(
      fontSize: MusicTypography.bodySize,
      fontFamily: themeText?.fontFamily,
      fontFamilyFallback: themeText?.fontFamilyFallback,
      color: colors.onSurface,
    );
    return Tooltip(
      message: help,
      child: Semantics(
        label: label.isEmpty ? '$value，$help' : '$value $label，$help',
        button: true,
        onTap: action,
        child: ExcludeSemantics(
          child: CupertinoButton(
            key: ValueKey('netease-personal-$id'),
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
            onPressed: action,
            child: desktop
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textStyle.copyWith(
                          fontSize: 21,
                          fontWeight: MusicTypography.titleWeight,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        style: textStyle.copyWith(
                          fontSize: MusicTypography.captionSize,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  )
                : Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: value,
                          style: const TextStyle(
                            fontWeight: MusicTypography.titleWeight,
                          ),
                        ),
                        if (unit.isNotEmpty)
                          TextSpan(
                            text: ' $unit',
                            style: const TextStyle(
                              fontSize: MusicTypography.footnoteSize,
                            ),
                          ),
                      ],
                    ),
                    style: textStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        ),
      ),
    );
  }
}
