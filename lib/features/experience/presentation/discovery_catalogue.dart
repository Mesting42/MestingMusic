import 'package:flutter/material.dart';

import '../../../core/cache/cached_browse_loader.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../shared/widgets/music_list_footer.dart';
import 'discovery_playlist_showcase.dart';
import 'editorial_widgets.dart';

typedef DiscoveryCatalogueLoader =
    Future<DiscoveryCatalogueBatch> Function(int page, int cursor);

class DiscoveryCatalogueBatch {
  const DiscoveryCatalogueBatch(
    this.cards, {
    this.more = false,
    this.cursor = 0,
  });
  final List<DiscoveryPlaylistCard> cards;
  final bool more;
  final int cursor;
}

/// The selected catalogue contributes slivers to the same discover viewport.
/// Pagination is isolated to that selection; old requests only update it
/// while it remains mounted and belongs to the same refresh generation.
class DiscoveryCatalogue extends StatefulWidget {
  const DiscoveryCatalogue({
    required this.load,
    this.header,
    this.textOnly = false,
    this.firstPage,
    this.onFirstPage,
    super.key,
  });
  final DiscoveryCatalogueLoader load;
  final Widget? header;
  final bool textOnly;
  final DiscoveryCatalogueBatch? firstPage;
  final ValueChanged<DiscoveryCatalogueBatch>? onFirstPage;

  @override
  State<DiscoveryCatalogue> createState() => DiscoveryCatalogueState();
}

class DiscoveryCatalogueState extends State<DiscoveryCatalogue> {
  final _browse = CachedBrowseLoader();
  final _cards = <DiscoveryPlaylistCard>[];
  bool _busy = true, _failed = false, _more = true, _failedReset = false;
  int _generation = 0, _page = 0, _cursor = 0;

  @override
  void initState() {
    super.initState();
    final saved = widget.firstPage;
    if (saved != null) {
      _cards.addAll(saved.cards);
      _more = saved.more;
      _page = 1;
      _cursor = saved.cursor;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _generation == 0) reload();
    });
  }

  @override
  void dispose() {
    _browse.dispose();
    super.dispose();
  }

  Future<void> reload() => _fetch(reset: true);

  Future<void> _fetch({bool reset = false}) async {
    if (!reset && (_busy || !_more)) return;
    final request = ++_generation;
    if (reset) _browse.reset();
    final page = reset ? 1 : _page + 1;
    final cursor = reset ? 0 : _cursor;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final batch = await _browse.load(
        key: page,
        request: () => widget.load(page, cursor),
        onUpdate: (previous, current) {
          if (!mounted || page > _page) return;
          // Replace just the revalidated page. Loaded later pages and the
          // user's scroll stay visible while first-page data refreshes.
          if (page == 1) widget.onFirstPage?.call(current);
          setState(() {
            replaceBrowsePage(
              _cards,
              previous.cards,
              current.cards,
              (card) => card.id,
              fallbackIndex: page == 1 ? 0 : _cards.length,
            );
            if (page == _page) {
              _cursor = current.cursor;
              _more = current.more && current.cards.isNotEmpty;
            }
          });
        },
      );
      if (!mounted || request != _generation) return;
      if (reset) widget.onFirstPage?.call(batch);
      setState(() {
        if (reset) _cards.clear();
        final known = _cards.map((card) => card.id).toSet();
        final additions = batch.cards
            .where((card) => known.add(card.id))
            .toList();
        _cards.addAll(additions);
        _page = page;
        _cursor = batch.cursor;
        _more = batch.more && additions.isNotEmpty;
      });
    } catch (_) {
      if (mounted && request == _generation) {
        setState(() {
          _failed = true;
          _failedReset = reset;
        });
      }
    } finally {
      if (mounted && request == _generation) setState(() => _busy = false);
    }
  }

  // The data and placeholder share their grid metrics. Text directories keep
  // the same ListTile padding, including the position of the chevron.
  Widget _grid(BuildContext context, {required bool skeleton}) =>
      SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = width >= 650 ? 3 : 2;
          const gap = 12.0;
          final cellWidth = (width - (columns - 1) * gap) / columns;
          final caption = MediaQuery.textScalerOf(context).scale(68);
          return SliverGrid.builder(
            itemCount: skeleton ? columns * 3 : _cards.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: gap,
              crossAxisSpacing: gap,
              mainAxisExtent: cellWidth / 1.19 + caption,
            ),
            itemBuilder: (context, index) => skeleton
                ? _CatalogueCardSkeleton(coverHeight: cellWidth / 1.19)
                : DiscoveryCoverCard(
                    key: ValueKey(_cards[index].id),
                    item: _cards[index],
                  ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final skeleton = _busy && _cards.isEmpty;
    return SliverMainAxisGroup(
      slivers: [
        if (widget.header case final header?) SliverToBoxAdapter(child: header),
        if (skeleton || _cards.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            sliver: widget.textOnly
                ? SliverList.builder(
                    itemCount: skeleton ? 9 : _cards.length,
                    itemBuilder: (context, index) {
                      if (skeleton) {
                        return const ExcludeSemantics(
                          child: ListTile(
                            title: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: MusicSkeletonBlock(width: 78, height: 14),
                            ),
                            trailing: MusicSkeletonBlock(width: 14, height: 14),
                          ),
                        );
                      }
                      final item = _cards[index];
                      return ListTile(
                        title: Text(item.title),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: item.open,
                      );
                    },
                  )
                : _grid(context, skeleton: skeleton),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
            child: _busy
                ? skeleton
                      ? const SizedBox.shrink()
                      : Semantics(
                          label: '正在加载更多内容',
                          child: const MusicSkeletonRows(
                            count: 1,
                            rowHeight: 55,
                          ),
                        )
                : _failed
                ? EditorialEmpty(
                    '内容暂时无法加载',
                    onRetry: _failedReset ? reload : () => _fetch(),
                  )
                : _cards.isEmpty
                ? const EditorialEmpty('平台暂未返回内容')
                : _more
                ? Center(
                    child: BetaActionButton(
                      onPressed: () => _fetch(),
                      child: const Text('加载更多'),
                    ),
                  )
                : MusicListEnd(label: '已到底'),
          ),
        ),
      ],
    );
  }
}

class _CatalogueCardSkeleton extends StatelessWidget {
  const _CatalogueCardSkeleton({required this.coverHeight});

  final double coverHeight;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MusicSkeletonBlock(height: coverHeight, radius: 18),
        const SizedBox(height: 8),
        const FractionallySizedBox(
          widthFactor: .9,
          child: MusicSkeletonBlock(height: 14),
        ),
        const SizedBox(height: 5),
        const FractionallySizedBox(
          widthFactor: .62,
          child: MusicSkeletonBlock(height: 12),
        ),
      ],
    ),
  );
}
